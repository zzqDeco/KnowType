import Foundation
import CoreGraphics
import KnowTypeAI
import KnowTypeCore

public struct CandidatePanelWindowState: Sendable, Equatable {
    public var isVisible: Bool
    public var anchorRect: CGRect
    public var anchorSource: CandidateAnchorSource
    public var viewModel: CandidatePanelViewModel
    public var selection: CandidatePanelSelection?
    public var paging: CandidatePanelPagingState
    public var layoutMode: CandidatePanelLayoutMode
    public var placementPreference: CandidatePanelPlacementPreference

    public init(
        isVisible: Bool = false,
        anchorRect: CGRect = .zero,
        anchorSource: CandidateAnchorSource = .none,
        viewModel: CandidatePanelViewModel = CandidatePanelViewModel(
            rawInput: "",
            prefixCandidates: [],
            continuationCandidates: []
        ),
        selection: CandidatePanelSelection? = nil,
        paging: CandidatePanelPagingState = CandidatePanelPagingState(),
        layoutMode: CandidatePanelLayoutMode = .adaptive,
        placementPreference: CandidatePanelPlacementPreference = .automatic
    ) {
        self.isVisible = isVisible
        self.anchorRect = anchorRect
        self.anchorSource = anchorSource
        self.viewModel = viewModel
        self.selection = selection
        self.paging = paging
        self.layoutMode = layoutMode
        self.placementPreference = placementPreference
    }
}

public struct CandidatePanelPagingState: Sendable, Equatable {
    public static let defaultPageSize = InputMethodRuntimePreferences.adaptiveCandidatePageSize

    public var currentPage: Int
    public var pageSize: Int

    public init(currentPage: Int = 0, pageSize: Int = Self.defaultPageSize) {
        self.currentPage = max(0, currentPage)
        self.pageSize = max(1, pageSize)
    }

    public func pageCount(totalRows: Int) -> Int {
        guard totalRows > 0 else {
            return 0
        }
        return (totalRows + pageSize - 1) / pageSize
    }

    public func visibleRange(totalRows: Int) -> Range<Int> {
        guard totalRows > 0 else {
            return 0..<0
        }
        let normalizedPage = min(currentPage, pageCount(totalRows: totalRows) - 1)
        let start = normalizedPage * pageSize
        let end = min(start + pageSize, totalRows)
        return start..<end
    }

    public func pageCount(in rows: [CandidatePanelRowItem]) -> Int {
        guard !rows.isEmpty else {
            return 0
        }
        let firstPageCapacity = pageZeroCapacity(in: rows)
        let remaining = rows.count - firstPageCapacity
        guard remaining > 0 else {
            return 1
        }
        return 1 + (remaining + pageSize - 1) / pageSize
    }

    public func visibleRange(in rows: [CandidatePanelRowItem]) -> Range<Int> {
        guard !rows.isEmpty else {
            return 0..<0
        }
        let totalPages = pageCount(in: rows)
        let normalizedPage = min(currentPage, max(totalPages - 1, 0))
        return visibleRange(forPage: normalizedPage, in: rows)
    }

    public func pageIndex(forRowIndex rowIndex: Int, in rows: [CandidatePanelRowItem]) -> Int {
        guard !rows.isEmpty else {
            return 0
        }
        let clampedRowIndex = min(max(rowIndex, 0), rows.count - 1)
        let firstPageCapacity = pageZeroCapacity(in: rows)
        guard clampedRowIndex >= firstPageCapacity else {
            return 0
        }
        return 1 + (clampedRowIndex - firstPageCapacity) / pageSize
    }

    func visibleRange(forPage page: Int, in rows: [CandidatePanelRowItem]) -> Range<Int> {
        guard !rows.isEmpty else {
            return 0..<0
        }
        let totalPages = pageCount(in: rows)
        let normalizedPage = min(max(page, 0), max(totalPages - 1, 0))
        let firstPageCapacity = pageZeroCapacity(in: rows)
        if normalizedPage == 0 {
            return 0..<firstPageCapacity
        }
        let start = firstPageCapacity + (normalizedPage - 1) * pageSize
        let end = min(start + pageSize, rows.count)
        return start..<end
    }

    private func pageZeroCapacity(in rows: [CandidatePanelRowItem]) -> Int {
        let expandedLimit = min(rows.count, pageSize + 1)
        let hasLeadingAIRow = rows.prefix(expandedLimit).contains { $0.kind == .aiRecommendation }
        return hasLeadingAIRow ? expandedLimit : min(rows.count, pageSize)
    }
}

public struct CandidatePanelState: Sendable, Equatable {
    public private(set) var windowState: CandidatePanelWindowState
    private(set) var cachedRowList: CandidatePanelRowList?

    public init(windowState: CandidatePanelWindowState = CandidatePanelWindowState()) {
        self.windowState = windowState
        self.cachedRowList = nil
    }

    public static func == (lhs: CandidatePanelState, rhs: CandidatePanelState) -> Bool {
        lhs.windowState == rhs.windowState
    }

    public mutating func update(
        rawInput: String,
        suggestion: SuggestionResponse?,
        anchorRect: CGRect = .zero,
        anchorSource: CandidateAnchorSource = .none,
        isDisplayable: Bool = true,
        pageSize: Int = CandidatePanelPagingState.defaultPageSize,
        layoutMode: CandidatePanelLayoutMode = .adaptive,
        placementPreference: CandidatePanelPlacementPreference = .automatic,
        preeditDisplayText: String? = nil,
        aiRecommendation: AIRecommendationState = .idle,
        modeStatusText: String? = nil,
        symbolCandidates: [InputSymbolCandidate] = [],
        preferredSelection: CandidatePanelSelection? = nil
    ) {
        let prefixCandidates = suggestion?.prefixCandidates ?? []
        let continuationCandidates = suggestion?.continuationCandidates ?? []
        let normalizedPreeditDisplayText = preeditDisplayText?.isEmpty == false
            ? preeditDisplayText
            : nil
        let viewModel = CandidatePanelViewModel(
            rawInput: rawInput,
            preeditDisplayText: normalizedPreeditDisplayText,
            modeStatusText: modeStatusText,
            prefixCandidates: prefixCandidates,
            continuationCandidates: continuationCandidates,
            aiRecommendation: aiRecommendation,
            symbolCandidates: symbolCandidates
        )
        let rowBuilder = CandidatePanelRowBuilder()
        let rowList = rowBuilder.buildRows(in: viewModel)
        let isVisible = isDisplayable && !rowList.isEmpty
        let selection = isVisible ? selectionAfterUpdate(
            rawInput: rawInput,
            viewModel: viewModel,
            pageableRows: rowList.pageableRows,
            rowBuilder: rowBuilder,
            preferredSelection: preferredSelection
        ) : nil
        let paging = isVisible
            ? pagingState(for: selection, in: rowList.pageableRows, pageSize: pageSize)
            : CandidatePanelPagingState(pageSize: pageSize)
        windowState = CandidatePanelWindowState(
            isVisible: isVisible,
            anchorRect: anchorRect,
            anchorSource: anchorSource,
            viewModel: viewModel,
            selection: selection,
            paging: paging,
            layoutMode: layoutMode,
            placementPreference: placementPreference
        )
        cachedRowList = rowList
    }

    public mutating func hide() {
        windowState = CandidatePanelWindowState()
        cachedRowList = nil
    }

    @discardableResult
    public mutating func clearModeStatusText() -> Bool {
        guard windowState.viewModel.modeStatusText != nil else {
            return false
        }
        windowState.viewModel.modeStatusText = nil
        let rowList = CandidatePanelRowBuilder().buildRows(in: windowState.viewModel)
        cachedRowList = rowList
        if rowList.isEmpty {
            windowState.isVisible = false
            windowState.selection = nil
            windowState.paging = CandidatePanelPagingState(pageSize: windowState.paging.pageSize)
        }
        return true
    }

    @discardableResult
    public mutating func moveSelection(_ navigation: InputCandidateNavigation) -> Bool {
        guard windowState.isVisible else {
            return false
        }
        let rows = pageableRows()
        let selectableRows = selectableRows(in: rows)
        guard !selectableRows.isEmpty else {
            return false
        }

        let currentRenderedIndex = windowState.selection
            .flatMap { selection in rows.firstIndex { $0.selection == selection } }
            ?? windowState.paging.visibleRange(in: rows).lowerBound
        let nextRenderedIndex: Int
        switch navigation {
        case .pageDown:
            nextRenderedIndex = firstSelectableRenderedIndex(
                onPage: windowState.paging.currentPage + 1,
                currentRenderedIndex: currentRenderedIndex,
                rows: rows
            )
        case .pageUp:
            nextRenderedIndex = firstSelectableRenderedIndex(
                onPage: windowState.paging.currentPage - 1,
                currentRenderedIndex: currentRenderedIndex,
                rows: rows
            )
        case .down, .right:
            nextRenderedIndex = adjacentSelectableRenderedIndex(
                from: currentRenderedIndex,
                step: 1,
                rows: rows
            )
        case .up, .left:
            nextRenderedIndex = adjacentSelectableRenderedIndex(
                from: currentRenderedIndex,
                step: -1,
                rows: rows
            )
        }
        guard rows.indices.contains(nextRenderedIndex),
              rows[nextRenderedIndex].isEnabled,
              let selection = rows[nextRenderedIndex].selection else {
            return false
        }
        windowState.selection = selection
        windowState.paging = pagingState(
            forRowIndex: nextRenderedIndex,
            in: rows,
            pageSize: windowState.paging.pageSize
        )
        return true
    }

    @discardableResult
    public mutating func selectVisibleRow(_ selection: CandidatePanelSelection) -> Bool {
        guard windowState.isVisible else {
            return false
        }
        let rows = pageableRows()
        let visibleRange = windowState.paging.visibleRange(in: rows)
        guard let rowIndex = rows[visibleRange].firstIndex(where: { $0.isEnabled && $0.selection == selection }) else {
            return false
        }
        windowState.selection = selection
        windowState.paging = pagingState(
            forRowIndex: rowIndex,
            in: rows,
            pageSize: windowState.paging.pageSize
        )
        return true
    }

    @discardableResult
    public mutating func selectVisiblePrefixCandidate(shortcutNumber number: Int) -> CandidatePanelSelection? {
        guard let selection = visibleNumberShortcutSelection(number),
              isPrefixCandidateSelection(selection) else {
            return nil
        }
        applyVisibleNumberShortcutSelection(selection)
        return selection
    }

    @discardableResult
    public mutating func selectVisibleNumberShortcut(_ number: Int) -> CandidatePanelSelection? {
        guard let selection = visibleNumberShortcutSelection(number) else {
            return nil
        }
        applyVisibleNumberShortcutSelection(selection)
        return selection
    }

    private func visibleNumberShortcutSelection(_ number: Int) -> CandidatePanelSelection? {
        guard windowState.isVisible,
              number > 0 else {
            return nil
        }
        let rows = pageableRows()
        let range = windowState.paging.visibleRange(in: rows)
        let visibleRows = rows[range].compactMap { row -> CandidatePanelSelection? in
            guard row.isEnabled, row.isNumberShortcutEligible else {
                return nil
            }
            return row.selection
        }
        let shortcutIndex = number - 1
        guard visibleRows.indices.contains(shortcutIndex) else {
            return nil
        }
        return visibleRows[shortcutIndex]
    }

    private mutating func applyVisibleNumberShortcutSelection(_ selection: CandidatePanelSelection) {
        windowState.selection = selection
        let rows = pageableRows()
        if let rowIndex = rows.firstIndex(where: { $0.isEnabled && $0.selection == selection }) {
            windowState.paging = pagingState(
                forRowIndex: rowIndex,
                in: rows,
                pageSize: windowState.paging.pageSize
            )
        }
    }

    private func isPrefixCandidateSelection(_ selection: CandidatePanelSelection) -> Bool {
        switch selection {
        case .prefixCandidate, .fullCandidate, .segmentCandidate:
            return true
        case .aiRecommendation, .continuationCandidate, .rawInput, .symbolCandidate:
            return false
        }
    }

    private func selectionAfterUpdate(
        rawInput: String,
        viewModel: CandidatePanelViewModel,
        pageableRows: [CandidatePanelRowItem],
        rowBuilder: CandidatePanelRowBuilder,
        preferredSelection: CandidatePanelSelection?
    ) -> CandidatePanelSelection? {
        if let preferredSelection,
           isValidSelection(preferredSelection, in: viewModel, pageableRows: pageableRows) {
            return preferredSelection
        }
        if windowState.viewModel.rawInput == rawInput,
           let selection = windowState.selection,
           canPreserveSelection(selection, in: viewModel, pageableRows: pageableRows) {
            return selection
        }
        return rowBuilder.defaultSelection(in: pageableRows)
    }

    private func isValidSelection(
        _ selection: CandidatePanelSelection,
        in viewModel: CandidatePanelViewModel,
        pageableRows: [CandidatePanelRowItem]
    ) -> Bool {
        guard pageableRows.contains(where: { $0.isEnabled && $0.selection == selection }) else {
            return false
        }

        switch selection {
        case .rawInput:
            return !viewModel.rawInput.isEmpty
        case .prefixCandidate(let index), .fullCandidate(let index), .segmentCandidate(let index):
            return viewModel.prefixCandidates.indices.contains(index)
        case .continuationCandidate(let index):
            return viewModel.continuationCandidates.indices.contains(index)
        case .aiRecommendation:
            return viewModel.aiRecommendation.isSelectableRecommendation
        case .symbolCandidate(let index):
            return viewModel.symbolCandidates.indices.contains(index)
        }
    }

    private func canPreserveSelection(
        _ selection: CandidatePanelSelection,
        in viewModel: CandidatePanelViewModel,
        pageableRows: [CandidatePanelRowItem]
    ) -> Bool {
        guard isValidSelection(selection, in: viewModel, pageableRows: pageableRows) else {
            return false
        }

        switch selection {
        case .rawInput:
            return windowState.viewModel.rawInput == viewModel.rawInput
        case .prefixCandidate(let index), .fullCandidate(let index), .segmentCandidate(let index):
            guard windowState.viewModel.prefixCandidates.indices.contains(index),
                  viewModel.prefixCandidates.indices.contains(index) else {
                return false
            }
            return windowState.viewModel.prefixCandidates[index].text == viewModel.prefixCandidates[index].text
        case .continuationCandidate(let index):
            guard windowState.viewModel.continuationCandidates.indices.contains(index),
                  viewModel.continuationCandidates.indices.contains(index) else {
                return false
            }
            return windowState.viewModel.continuationCandidates[index].text == viewModel.continuationCandidates[index].text
        case .aiRecommendation:
            return windowState.viewModel.aiRecommendation == viewModel.aiRecommendation
                && viewModel.aiRecommendation.isSelectableRecommendation
        case .symbolCandidate(let index):
            guard windowState.viewModel.symbolCandidates.indices.contains(index),
                  viewModel.symbolCandidates.indices.contains(index) else {
                return false
            }
            return windowState.viewModel.symbolCandidates[index] == viewModel.symbolCandidates[index]
        }
    }

    private func pageableRows() -> [CandidatePanelRowItem] {
        cachedRowList?.pageableRows ?? pageableRows(in: windowState.viewModel)
    }

    private func selectableRows(in rows: [CandidatePanelRowItem]) -> [CandidatePanelSelection] {
        rows.compactMap { $0.isEnabled ? $0.selection : nil }
    }

    private func pageableRows(in viewModel: CandidatePanelViewModel) -> [CandidatePanelRowItem] {
        CandidatePanelRowBuilder().buildRows(in: viewModel).pageableRows
    }

    private func firstSelectableRenderedIndex(
        onPage page: Int,
        currentRenderedIndex: Int,
        rows: [CandidatePanelRowItem]
    ) -> Int {
        let pageCount = windowState.paging.pageCount(in: rows)
        let targetPage = min(max(page, 0), max(pageCount - 1, 0))
        guard targetPage != windowState.paging.currentPage else {
            return currentRenderedIndex
        }
        let currentPageRange = windowState.paging.visibleRange(
            forPage: windowState.paging.currentPage,
            in: rows
        )
        let targetPageRange = windowState.paging.visibleRange(
            forPage: targetPage,
            in: rows
        )
        guard !targetPageRange.isEmpty else {
            return currentRenderedIndex
        }
        let currentOffset = max(0, currentRenderedIndex - currentPageRange.lowerBound)
        let preferredIndex = min(
            targetPageRange.lowerBound + currentOffset,
            max(targetPageRange.upperBound - 1, targetPageRange.lowerBound)
        )
        if let forward = firstSelectableIndex(
            in: rows,
            range: preferredIndex..<targetPageRange.upperBound,
            direction: 1
        ) {
            return forward
        }
        if let backward = firstSelectableIndex(
            in: rows,
            range: targetPageRange.lowerBound...preferredIndex,
            direction: -1
        ) {
            return backward
        }
        return currentRenderedIndex
    }

    private func adjacentSelectableRenderedIndex(
        from currentRenderedIndex: Int,
        step: Int,
        rows: [CandidatePanelRowItem]
    ) -> Int {
        guard step != 0 else {
            return currentRenderedIndex
        }
        var index = currentRenderedIndex + step
        while rows.indices.contains(index) {
            if rows[index].isEnabled && rows[index].selection != nil {
                return index
            }
            index += step
        }
        return currentRenderedIndex
    }

    private func firstSelectableIndex<R: Sequence>(
        in rows: [CandidatePanelRowItem],
        range: R,
        direction: Int
    ) -> Int? where R.Element == Int {
        var indexes = Array(range)
        if direction < 0 {
            indexes.reverse()
        }
        return indexes.first { rows.indices.contains($0) && rows[$0].isEnabled && rows[$0].selection != nil }
    }

    private func pagingState(
        for selection: CandidatePanelSelection?,
        in rows: [CandidatePanelRowItem],
        pageSize: Int
    ) -> CandidatePanelPagingState {
        guard let selection,
              let rowIndex = rows.firstIndex(where: { $0.isEnabled && $0.selection == selection }) else {
            return CandidatePanelPagingState(pageSize: pageSize)
        }
        return pagingState(forRowIndex: rowIndex, in: rows, pageSize: pageSize)
    }

    private func pagingState(
        forRowIndex rowIndex: Int,
        in rows: [CandidatePanelRowItem],
        pageSize: Int
    ) -> CandidatePanelPagingState {
        let normalizedPageSize = max(1, pageSize)
        let currentPage = CandidatePanelPagingState(pageSize: normalizedPageSize)
            .pageIndex(forRowIndex: rowIndex, in: rows)
        return CandidatePanelPagingState(
            currentPage: currentPage,
            pageSize: normalizedPageSize
        )
    }
}
