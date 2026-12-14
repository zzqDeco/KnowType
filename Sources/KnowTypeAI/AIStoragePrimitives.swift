import Darwin
import Foundation

// MARK: - Acyclic Global File-Lock Ordering DAG
//
// Cross-process file locks and in-process store locks MUST follow this strict
// acyclic ordering and MUST NEVER be held across an `await`:
//
//   acceptedLearningFileLock (+ flock)
//     ├─▶ AIAcceptedLearningStore.lock
//     ├─▶ acceptedFeedbackFileLock (+ flock) ─▶ AIAcceptedFeedbackStore.lock
//     └─▶ lexicalProfileFileLock (+ flock)   ─▶ LexicalProfileStore.lock ─▶ LexicalProfileRefreshGate.lock
//

let acceptedLearningFileLock = NSLock()
let acceptedFeedbackFileLock = NSLock()
let lexicalProfileFileLock = NSLock()

func lexicalProfileLockURL(jsonURL: URL?, markdownURL: URL?) -> URL? {
    (jsonURL ?? markdownURL)?
        .deletingLastPathComponent()
        .appendingPathComponent("lexical-profile.lock")
}

func withLexicalProfileFileLock<T>(
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExclusiveFileLock(
        inProcessLock: lexicalProfileFileLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body
    )
}

func withExistingLexicalProfileFileLock<T>(
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExistingExclusiveFileLock(
        inProcessLock: lexicalProfileFileLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body
    )
}

// MARK: - POSIX Syscall Helpers

private func posixError(from code: Int32 = errno) -> Error {
    POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
}

private func openWithEINTR(_ path: String, flags: Int32, mode: mode_t) -> Int32 {
    path.withCString { cPath in
        while true {
            let fd = Darwin.open(cPath, flags, mode)
            if fd >= 0 || errno != EINTR {
                return fd
            }
        }
    }
}

private func fchmodWithEINTR(_ fd: Int32, mode: mode_t) -> Int32 {
    while true {
        let result = Darwin.fchmod(fd, mode)
        if result == 0 || errno != EINTR {
            return result
        }
    }
}

private func flockWithEINTR(_ fd: Int32, operation: Int32) -> Int32 {
    while true {
        let result = flock(fd, operation)
        if result == 0 || errno != EINTR {
            return result
        }
    }
}

private func writeAllWithEINTR(_ fd: Int32, data: Data) throws {
    guard !data.isEmpty else { return }
    try data.withUnsafeBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress else { return }
        var written = 0
        while written < data.count {
            let result = Darwin.write(
                fd,
                baseAddress.advanced(by: written),
                data.count - written
            )
            if result < 0 {
                if errno == EINTR { continue }
                throw posixError()
            }
            if result == 0 {
                throw CocoaError(.fileWriteUnknown)
            }
            written += result
        }
    }
}

private func preadByteWithEINTR(_ fd: Int32, offset: off_t) throws -> UInt8? {
    var byte: UInt8 = 0
    while true {
        let result = Darwin.pread(fd, &byte, 1, offset)
        if result == 1 {
            return byte
        }
        if result == 0 {
            return nil
        }
        if errno == EINTR {
            continue
        }
        throw posixError()
    }
}

func isStorageNoSuchFileError(_ error: Error) -> Bool {
    var current: NSError? = error as NSError
    var visited: Set<ObjectIdentifier> = []
    while let nsError = current {
        guard visited.insert(ObjectIdentifier(nsError)).inserted else { return false }
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == NSFileNoSuchFileError
                || nsError.code == NSFileReadNoSuchFileError {
                return true
            }
        } else if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(ENOENT) {
            return true
        }
        current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return false
}

// MARK: - Private Atomic File Writes

func writePrivateTemporaryFile(
    data: Data,
    nextTo destinationURL: URL,
    suffix: String = "tmp",
    fileManager: FileManager = .default,
    beforeWrite: (() throws -> Void)? = nil,
    beforePermissions: (() throws -> Void)? = nil
) throws -> URL {
    let directory = destinationURL.deletingLastPathComponent()
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    try beforeWrite?()

    var temporaryURL: URL?
    var fd: Int32 = -1
    for _ in 0..<16 {
        let candidate = directory.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).\(UUID().uuidString).\(suffix)"
        )
        let opened = openWithEINTR(
            candidate.path,
            flags: O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
            mode: mode_t(0o600)
        )
        if opened >= 0 {
            temporaryURL = candidate
            fd = opened
            break
        }
        let err = errno
        if err == EEXIST {
            continue
        }
        throw posixError(from: err)
    }
    guard let tempURL = temporaryURL, fd >= 0 else {
        throw CocoaError(.fileWriteUnknown)
    }

    var closed = false
    do {
        try beforePermissions?()
        guard fchmodWithEINTR(fd, mode: mode_t(0o600)) == 0 else {
            throw posixError()
        }
        try writeAllWithEINTR(fd, data: data)
        closed = true
        if Darwin.close(fd) != 0, errno != EINTR {
            throw posixError()
        }
        return tempURL
    } catch {
        if !closed {
            _ = Darwin.close(fd)
        }
        _ = tempURL.path.withCString { Darwin.unlink($0) }
        throw error
    }
}

func atomicRename(from sourceURL: URL, to destinationURL: URL) throws {
    let result = sourceURL.path.withCString { sourcePath in
        destinationURL.path.withCString { destinationPath in
            Darwin.rename(sourcePath, destinationPath)
        }
    }
    guard result == 0 else {
        throw posixError()
    }
}

func secureAtomicWrite(
    _ data: Data,
    to url: URL,
    fileManager: FileManager = .default,
    beforeWrite: (() throws -> Void)? = nil,
    beforePermissions: (() throws -> Void)? = nil,
    beforeRename: (() throws -> Void)? = nil
) throws {
    let temporaryURL = try writePrivateTemporaryFile(
        data: data,
        nextTo: url,
        fileManager: fileManager,
        beforeWrite: beforeWrite,
        beforePermissions: beforePermissions
    )
    do {
        try beforeRename?()
        try atomicRename(from: temporaryURL, to: url)
    } catch {
        _ = temporaryURL.path.withCString { Darwin.unlink($0) }
        throw error
    }
}

// MARK: - Cross-Process Exclusive File Locks

func withExclusiveFileLock<T>(
    inProcessLock: NSLock,
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    inProcessLock.lock()
    defer { inProcessLock.unlock() }

    guard let lockURL else {
        return try body()
    }

    try fileManager.createDirectory(
        at: lockURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let fd = openWithEINTR(
        lockURL.path,
        flags: O_CREAT | O_RDWR | O_CLOEXEC,
        mode: mode_t(0o600)
    )
    guard fd >= 0 else {
        throw posixError()
    }
    defer { _ = Darwin.close(fd) }
    _ = fchmodWithEINTR(fd, mode: mode_t(0o600))
    guard flockWithEINTR(fd, operation: LOCK_EX) == 0 else {
        throw posixError()
    }
    defer { _ = flockWithEINTR(fd, operation: LOCK_UN) }
    return try body()
}

func withExistingExclusiveFileLock<T, R>(
    inProcessLock: NSLock,
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T,
    commit: (T) throws -> R
) throws -> R {
    inProcessLock.lock()
    defer { inProcessLock.unlock() }

    guard let lockURL else {
        return try commit(body())
    }

    func openExistingReadOnlyLockFD() throws -> Int32? {
        let fd = openWithEINTR(lockURL.path, flags: O_RDONLY | O_CLOEXEC, mode: 0)
        if fd >= 0 {
            return fd
        }
        let err = errno
        if err == ENOENT || err == ENOTDIR {
            return nil
        }
        throw posixError(from: err)
    }

    if let fd = try openExistingReadOnlyLockFD() {
        defer { _ = Darwin.close(fd) }
        guard flockWithEINTR(fd, operation: LOCK_EX) == 0 else {
            throw posixError()
        }
        defer { _ = flockWithEINTR(fd, operation: LOCK_UN) }
        return try commit(body())
    }

    let initialResult = try body()
    if let fd = try openExistingReadOnlyLockFD() {
        defer { _ = Darwin.close(fd) }
        guard flockWithEINTR(fd, operation: LOCK_EX) == 0 else {
            throw posixError()
        }
        defer { _ = flockWithEINTR(fd, operation: LOCK_UN) }
        return try commit(body())
    }
    return try commit(initialResult)
}

func withExistingExclusiveFileLock<T>(
    inProcessLock: NSLock,
    lockURL: URL?,
    fileManager: FileManager = .default,
    _ body: () throws -> T
) throws -> T {
    try withExistingExclusiveFileLock(
        inProcessLock: inProcessLock,
        lockURL: lockURL,
        fileManager: fileManager,
        body,
        commit: { $0 }
    )
}

// MARK: - Raw 0x0A JSONL Line Splitting & Appending

func splitJSONLLines(in data: Data) -> [Data] {
    guard !data.isEmpty else { return [] }
    var rows: [Data] = []
    var start = data.startIndex
    var index = data.startIndex

    func appendRow(from lineStart: Data.Index, to lineEnd: Data.Index) {
        var end = lineEnd
        if end > lineStart, data[data.index(before: end)] == 0x0D {
            end = data.index(before: end)
        }
        guard end > lineStart else { return }
        let slice = data[lineStart..<end]
        let isASCIIWhitespaceOnly = slice.allSatisfy { byte in
            byte == 0x20 || byte == 0x09 || byte == 0x0D
        }
        guard !isASCIIWhitespaceOnly else { return }
        rows.append(Data(slice))
    }

    while index < data.endIndex {
        if data[index] == 0x0A {
            appendRow(from: start, to: index)
            start = data.index(after: index)
        }
        index = data.index(after: index)
    }
    if start < data.endIndex {
        appendRow(from: start, to: data.endIndex)
    }
    return rows
}

func appendJSONLLine(
    _ encodedJSON: Data,
    to url: URL,
    fileManager: FileManager = .default
) throws {
    try fileManager.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    var line = encodedJSON
    line.append(0x0A)

    let fd = openWithEINTR(url.path, flags: O_RDWR | O_CLOEXEC, mode: 0)
    if fd < 0 {
        let err = errno
        if err == ENOENT {
            try secureAtomicWrite(line, to: url, fileManager: fileManager)
            return
        }
        throw posixError(from: err)
    }
    defer { _ = Darwin.close(fd) }

    var metadata = stat()
    guard Darwin.fstat(fd, &metadata) == 0 else {
        throw posixError()
    }
    if metadata.st_size > 0 {
        guard let finalByte = try preadByteWithEINTR(fd, offset: metadata.st_size - 1) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if finalByte != 0x0A {
            line.insert(0x0A, at: line.startIndex)
        }
    }
    guard Darwin.lseek(fd, 0, SEEK_END) >= 0 else {
        throw posixError()
    }
    try writeAllWithEINTR(fd, data: line)
}
