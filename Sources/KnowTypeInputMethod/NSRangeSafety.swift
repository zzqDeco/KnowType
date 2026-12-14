import CoreGraphics
import Foundation

extension NSRange {
    var isValidNonNegativeRange: Bool {
        location != NSNotFound
            && length != NSNotFound
            && location >= 0
            && length >= 0
    }

    var isValidCollapsedRange: Bool {
        isValidNonNegativeRange && length == 0
    }

    var safeEndLocation: Int? {
        guard isValidNonNegativeRange else {
            return nil
        }
        let (end, overflow) = location.addingReportingOverflow(length)
        guard !overflow, end != NSNotFound else {
            return nil
        }
        return end
    }

    func safeOffsetEndLocation(byUTF16Length utf16Length: Int) -> Int? {
        guard isValidNonNegativeRange else {
            return nil
        }
        return Self.safeOffsetEndLocation(from: location, byUTF16Length: utf16Length)
    }

    static func safeOffsetEndLocation(from startLocation: Int, byUTF16Length utf16Length: Int) -> Int? {
        guard startLocation != NSNotFound,
              startLocation >= 0,
              utf16Length >= 0 else {
            return nil
        }
        let (end, overflow) = startLocation.addingReportingOverflow(utf16Length)
        guard !overflow, end != NSNotFound else {
            return nil
        }
        return end
    }

    static func safeInsertionStartLocation(
        selectedRange: NSRange,
        markedRange: NSRange?
    ) -> Int? {
        guard let selectedEnd = selectedRange.safeEndLocation else {
            return nil
        }
        guard let markedRange,
              markedRange.length > 0,
              let markedEnd = markedRange.safeEndLocation,
              selectedRange.location >= markedRange.location,
              selectedEnd <= markedEnd else {
            return selectedRange.location
        }
        return markedRange.location
    }
}

extension CGRect {
    var hasAllFiniteGeometry: Bool {
        !isNull
            && !isInfinite
            && origin.x.isFinite
            && origin.y.isFinite
            && size.width.isFinite
            && size.height.isFinite
            && minX.isFinite
            && minY.isFinite
            && maxX.isFinite
            && maxY.isFinite
            && midX.isFinite
            && midY.isFinite
    }
}
