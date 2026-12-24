import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class BoardStore: ObservableObject {
    @Published var board: Board
    @Published private(set) var pages: [BoardPage]
    @Published private(set) var activePageIndex: Int = 0
    @Published private(set) var fileURL: URL?
    @Published private(set) var isDirty = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var lastFileError: String?
    @Published var terraformReceipt: TerraformReceipt?
    private(set) var documentSession = UUID()
    var undoTitle: String { undoStack.last?.actionName.map { "Undo " + $0 } ?? "Undo" }
    var redoTitle: String { redoStack.last?.actionName.map { "Redo " + $0 } ?? "Redo" }
    @Published var isShowingTemplateGallery = false
    @Published var isShowingMermaidImport = false
    @Published var isShowingAIHelp = false
    @Published var isFindBarPresented = false
    @Published var selectedNodeID: DiagramNode.ID?
    @Published var selectedNodeIDs: Set<DiagramNode.ID> = []
    @Published var selectedEdgeID: DiagramEdge.ID?
    @Published var selectedGroupID: DiagramGroup.ID?
    @Published var connectionSourceNodeID: DiagramNode.ID?
    @Published var activeTool: CanvasTool = .select {
        didSet {
            if activeTool != .connect {
                connectionSourceNodeID = nil
            }
        }
    }
    @Published var activeConnectorKind: ConnectorKind = .generic
    @Published var viewportOffset = CGSize(width: 40, height: 40)
    @Published var zoom: CGFloat = 1
    @Published var snapToGrid = true
    @Published var isTextInputFocused = false

    let routeCache = BoardRouteCache()
    var viewportSize = CGSize(width: 960, height: 640)
    var lastExportOptions = BoardExportOptions()

    let minimumZoom: CGFloat = 0.35
    let maximumZoom: CGFloat = 2.5
    let gridSize: Double = 32
    let minimumNodeWidth: Double = 120
    let minimumNodeHeight: Double = 72

    private let maximumHistoryDepth = 100
    private var savedPagesSnapshot: [BoardPage]
    private var undoStack: [BoardHistoryState] = []
    private var redoStack: [BoardHistoryState] = []
    private var activeInspectorTextEdit: InspectorTextEdit?
    private var hasPresentedSymbolAvailabilityWarning = false

    var isInspectorTextEditingActive: Bool {
        activeInspectorTextEdit != nil
    }

    init(board: Board = .blank, pages: [BoardPage]? = nil, activePageIndex: Int = 0) {
        let initialPages = (pages?.isEmpty == false) ? pages! : [BoardPage(from: board, pageName: "Page 1")]
        let clampedIndex = min(max(activePageIndex, 0), initialPages.count - 1)
        self.pages = initialPages
        self.activePageIndex = clampedIndex
        let resolvedBoard = initialPages[clampedIndex].asBoard(documentName: board.name)
        self.board = resolvedBoard
        self.savedPagesSnapshot = initialPages
    }

    var documentTitle: String {
        "\(board.name)\(isDirty ? " *" : "")"
    }

    var selectedNode: DiagramNode? {
        guard selectedNodeIDs.count == 1 else { return nil }
        guard let selectedNodeID else { return nil }
        return board.nodes.first { $0.id == selectedNodeID }
    }

    var selectedNodes: [DiagramNode] {
        board.nodes.filter { selectedNodeIDs.contains($0.id) }
    }

    var selectedEdge: DiagramEdge? {
        guard let selectedEdgeID else { return nil }
        return board.edges.first { $0.id == selectedEdgeID }
    }

    var selectedGroup: DiagramGroup? {
        guard let selectedGroupID else { return nil }
        return board.groups.first { $0.id == selectedGroupID }
    }

    var hasSelection: Bool {
        !selectedNodeIDs.isEmpty || selectedEdgeID != nil || selectedGroupID != nil
    }

    var hasMultipleSelectedNodes: Bool {
        selectedNodeIDs.count > 1
    }

    var canAlignSelectedNodes: Bool {
        selectedNodeIDs.count >= 2
    }

    var canDistributeSelectedNodes: Bool {
        selectedNodeIDs.count >= 3
    }

    var canGroupSelectedNodes: Bool {
        selectedNodeIDs.count >= 2 && selectedGroupID == nil
    }

    var canUngroupSelection: Bool {
        selectedGroupID != nil
    }

    var canCopySelection: Bool {
        !selectedNodeIDs.isEmpty
    }

    var canPasteSelection: Bool {
        canPasteSelection(from: .general)
    }

    var canReorderSelection: Bool {
        !selectedNodeIDs.isEmpty
    }

    var canConnectSelectedNodes: Bool {
        selectedNodeIDs.count == 2
    }

    var canSelectAllNodes: Bool {
        !board.nodes.isEmpty
    }

    var canZoomToSelection: Bool {
        !selectedNodeIDs.isEmpty || selectedEdgeID != nil
    }

    func selectAllNodes() {
        let selectable = board.nodes.filter { !$0.isHidden }
        guard !selectable.isEmpty else { return }
        selectNodes(Set(selectable.map(\.id)))
    }

    // MARK: - Multi-Page Management

    func syncActivePage() {
        guard pages.indices.contains(activePageIndex) else { return }
        pages[activePageIndex].nodes = board.nodes
        pages[activePageIndex].edges = board.edges
        pages[activePageIndex].groups = board.groups
        pages[activePageIndex].backgroundStyle = board.backgroundStyle
        pages[activePageIndex].lineJumpsEnabled = board.lineJumpsEnabled
    }

    func selectPage(at index: Int) {
        guard pages.indices.contains(index), index != activePageIndex else { return }
        endInspectorTextEditing()
        syncActivePage()
        activePageIndex = index
        board = pages[index].asBoard(documentName: board.name)
        resetInteractionState()
        routeCache.invalidate()
    }

    func addPage(named name: String? = nil, actionName: String? = nil) {
        endInspectorTextEditing()
        syncActivePage()
        registerUndoSnapshot(actionName: actionName)

        let pageName = name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? name!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Page \(pages.count + 1)"
        let newPage = BoardPage(name: pageName, backgroundStyle: board.backgroundStyle, lineJumpsEnabled: board.lineJumpsEnabled)
        pages.append(newPage)
        activePageIndex = pages.count - 1
        board = newPage.asBoard(documentName: board.name)
        resetInteractionState()
        routeCache.invalidate()
        markDirty()
    }

    func duplicateActivePage() {
        endInspectorTextEditing()
        syncActivePage()
        guard pages.indices.contains(activePageIndex) else { return }
        registerUndoSnapshot()

        let current = pages[activePageIndex]
        let copy = BoardPage(
            id: UUID(),
            name: "\(current.name) Copy",
            nodes: current.nodes,
            edges: current.edges,
            groups: current.groups,
            backgroundStyle: current.backgroundStyle,
            lineJumpsEnabled: current.lineJumpsEnabled
        )
        let insertIndex = activePageIndex + 1
        pages.insert(copy, at: insertIndex)
        activePageIndex = insertIndex
        board = copy.asBoard(documentName: board.name)
        resetInteractionState()
        routeCache.invalidate()
        markDirty()
    }

    func renamePage(at index: Int, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pages.indices.contains(index), !trimmed.isEmpty, pages[index].name != trimmed else { return }
        syncActivePage()
        registerUndoSnapshot()
        pages[index].name = trimmed
        markDirty()
    }

    func deletePage(at index: Int) {
        guard pages.count > 1, pages.indices.contains(index) else { return }
        endInspectorTextEditing()
        syncActivePage()
        registerUndoSnapshot()

        let activeID = pages[activePageIndex].id
        pages.remove(at: index)
        if let survivingIndex = pages.firstIndex(where: { $0.id == activeID }) {
            activePageIndex = survivingIndex
        } else {
            activePageIndex = min(index, pages.count - 1)
            board = pages[activePageIndex].asBoard(documentName: board.name)
            resetInteractionState()
            routeCache.invalidate()
        }
        markDirty()
    }

    func loadTemplate(_ template: BoardTemplate) {
        guard confirmDiscardingUnsavedChangesIfNeeded() else { return }
        let templatePages = template.makePages()
        let effectivePages = templatePages.isEmpty ? [BoardPage(name: "Page 1")] : templatePages
        let documentName = template.id == "blank" ? "Untitled Board" : template.title
        pages = effectivePages
        activePageIndex = 0
        board = effectivePages[0].asBoard(documentName: documentName)
        savedPagesSnapshot = pages
        fileURL = nil
        clearHistory()
        resetInteractionState()
        routeCache.invalidate()
        refreshDirtyState()
        if board.nodes.isEmpty {
            resetViewport()
        } else {
            zoomToFit()
        }
    }

    // MARK: - Lock, Hide, Metadata, Auto-Layout, Find & Mermaid

    func setLocked(_ locked: Bool, for ids: Set<DiagramNode.ID>) {
        let affected = board.nodes.indices.filter { ids.contains(board.nodes[$0].id) && board.nodes[$0].isLocked != locked }
        guard !affected.isEmpty else { return }
        registerUndoSnapshot()
        for index in affected {
            board.nodes[index].isLocked = locked
        }
        markDirty()
    }

    func toggleLock(for id: DiagramNode.ID) {
        guard let node = board.nodes.first(where: { $0.id == id }) else { return }
        setLocked(!node.isLocked, for: [id])
    }

    func setHidden(_ hidden: Bool, for ids: Set<DiagramNode.ID>) {
        let affected = board.nodes.indices.filter { ids.contains(board.nodes[$0].id) && board.nodes[$0].isHidden != hidden }
        guard !affected.isEmpty else { return }
        registerUndoSnapshot()
        for index in affected {
            board.nodes[index].isHidden = hidden
        }
        if hidden {
            selectedNodeIDs.subtract(ids)
            selectedNodeID = primaryNodeID(in: selectedNodeIDs)
        }
        markDirty()
    }

    func toggleHidden(for id: DiagramNode.ID) {
        guard let node = board.nodes.first(where: { $0.id == id }) else { return }
        setHidden(!node.isHidden, for: [id])
    }

    func showAllHiddenNodes() {
        let hiddenIDs = Set(board.nodes.filter(\.isHidden).map(\.id))
        guard !hiddenIDs.isEmpty else { return }
        setHidden(false, for: hiddenIDs)
    }

    func addMetadataField(to nodeID: DiagramNode.ID, key: String = "Key", value: String = "") {
        guard let index = board.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        registerUndoSnapshot()
        board.nodes[index].metadata.append(NodeMetadataField(key: key, value: value))
        markDirty()
    }

    func updateMetadataField(nodeID: DiagramNode.ID, fieldID: NodeMetadataField.ID, key: String? = nil, value: String? = nil) {
        guard let nodeIndex = board.nodes.firstIndex(where: { $0.id == nodeID }),
              let fieldIndex = board.nodes[nodeIndex].metadata.firstIndex(where: { $0.id == fieldID }) else {
            return
        }
        let field = board.nodes[nodeIndex].metadata[fieldIndex]
        guard key.map({ $0 != field.key }) ?? false || value.map({ $0 != field.value }) ?? false else { return }
        registerUndoSnapshot()
        if let key { board.nodes[nodeIndex].metadata[fieldIndex].key = key }
        if let value { board.nodes[nodeIndex].metadata[fieldIndex].value = value }
        markDirty()
    }

    func removeMetadataField(nodeID: DiagramNode.ID, fieldID: NodeMetadataField.ID) {
        guard let nodeIndex = board.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        guard board.nodes[nodeIndex].metadata.contains(where: { $0.id == fieldID }) else { return }
        registerUndoSnapshot()
        board.nodes[nodeIndex].metadata.removeAll { $0.id == fieldID }
        markDirty()
    }

    func autoLayout(direction: AutoLayoutDirection = .leftToRight) {
        let positions = AutoLayoutEngine.layout(nodes: board.nodes, edges: board.edges, direction: direction)
        guard !positions.isEmpty else { return }
        registerUndoSnapshot()
        for index in board.nodes.indices {
            if let point = positions[board.nodes[index].id] {
                board.nodes[index].x = Double(point.x)
                board.nodes[index].y = Double(point.y)
            }
        }
        markDirty()
        zoomToFit()
    }

    func matchingNodeIDs(for query: String) -> [DiagramNode.ID] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        return board.nodes.compactMap { node in
            let haystack = (
                [node.title, node.subtitle, node.notes]
                + node.metadata.flatMap { [$0.key, $0.value] }
            ).joined(separator: " ").lowercased()
            return haystack.contains(trimmed) ? node.id : nil
        }
    }

    func focusNode(_ id: DiagramNode.ID) {
        guard let index = board.nodes.firstIndex(where: { $0.id == id }) else { return }
        if board.nodes[index].isHidden {
            setHidden(false, for: [id])
        }
        selectNode(id)
        let node = board.nodes[index]
        panViewportToCenter(worldPoint: CGPoint(x: node.x + node.width / 2, y: node.y + node.height / 2))
    }

    func copyAsMermaid(to pasteboard: NSPasteboard = .general) {
        let mermaid = MermaidCodec.exportMermaid(board: board)
        pasteboard.clearContents()
        pasteboard.setString(mermaid, forType: .string)
    }

    func exportMermaid() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(exportFileBaseName).mmd"
        panel.title = "Export Mermaid Flowchart"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let mermaid = MermaidCodec.exportMermaid(board: board)
        do {
            try withSecurityScopedAccess(to: url) {
                try mermaid.write(to: url, atomically: true, encoding: .utf8)
            }
            lastFileError = nil
        } catch {
            presentFileError(error)
        }
    }

    @discardableResult
    func insertTerraformDiagram(_ result: TerraformDiagramResult, intoNewPage: Bool = false,
                                projectName: String? = nil) -> Bool {
        let imported = result.board
        guard result.isUsable else { return false }
        let action = "Import Terraform Configuration"
        endInspectorTextEditing()
        if intoNewPage {
            let base = projectName ?? imported.name
            let existing = Set(pages.map { $0.name.lowercased() })
            var name = base
            var index = 2
            while existing.contains(name.lowercased()) {
                name = "\(base) \(index)"
                index += 1
            }
            addPage(named: name, actionName: action)
        } else {
            registerUndoSnapshot(actionName: action)
        }
        let existing = bounds(for: board.nodes)
        let origin = board.nodes.isEmpty ? CGPoint(x: 64, y: 64)
            : CGPoint(x: existing.maxX + 96, y: existing.minY)
        resetInteractionState()
        paste(InfraCanvasClipboardPayload(nodes: imported.nodes, edges: imported.edges, groups: imported.groups),
              atWorldPoint: origin, registerUndo: false)
        zoomToSelection(padding: 28)
        return true
    }

    func importMermaid(_ source: String, intoNewPage: Bool = false) {
        let imported = MermaidCodec.importMermaid(source, boardName: board.name)
        guard !imported.nodes.isEmpty else { return }

        if intoNewPage {
            addPage(named: "Mermaid Import")
        } else {
            registerUndoSnapshot()
        }

        if intoNewPage {
            board.nodes = imported.nodes
            board.edges = imported.edges
            board.groups = imported.groups
        } else {
            board.nodes.append(contentsOf: imported.nodes)
            board.edges.append(contentsOf: imported.edges)
            board.groups.append(contentsOf: imported.groups)
        }
        selectNodes(Set(imported.nodes.map(\.id)))
        markDirty()
        zoomToFit()
    }

    func handleEscape() {
        if connectionSourceNodeID != nil {
            cancelPendingConnection()
        } else if activeTool != .select {
            activeTool = .select
        } else if hasSelection {
            selectNode(nil, activateSelectTool: false)
        }
    }

    func undo() {
        endInspectorTextEditing()
        guard let previousState = undoStack.popLast() else { return }
        redoStack.append(historySnapshot(actionName: previousState.actionName))
        trimHistoryStack(&redoStack)
        restore(previousState)
        updateHistoryAvailability()
    }

    func redo() {
        endInspectorTextEditing()
        guard let nextState = redoStack.popLast() else { return }
        undoStack.append(historySnapshot(actionName: nextState.actionName))
        trimHistoryStack(&undoStack)
        restore(nextState)
        updateHistoryAvailability()
    }

    func beginUndoableAction() {
        registerUndoSnapshot()
    }

    func endInspectorTextEditing() {
        activeInspectorTextEdit = nil
    }

    func toggleBackgroundStyle() {
        setBackgroundStyle(board.backgroundStyle == .grid ? .solid : .grid)
    }

    func setBackgroundStyle(_ backgroundStyle: BoardBackgroundStyle) {
        guard board.backgroundStyle != backgroundStyle else { return }

        registerUndoSnapshot()
        board.backgroundStyle = backgroundStyle
        markDirty()
    }

    func setLineJumpsEnabled(_ enabled: Bool) {
        guard board.lineJumpsEnabled != enabled else { return }

        registerUndoSnapshot()
        board.lineJumpsEnabled = enabled
        markDirty()
    }

    func validateSymbolAvailabilityIfNeeded() {
        guard !hasPresentedSymbolAvailabilityWarning else { return }

        let requiredSymbols = Set(
            ComponentTemplate.library.map(\.symbolName)
            + board.nodes.map(\.symbolName)
            + CanvasTool.allCases.map(\.symbolName)
        )
        let unavailableSymbols = SymbolCatalog.unavailableNames(in: requiredSymbols)
        guard !unavailableSymbols.isEmpty else { return }

        hasPresentedSymbolAvailabilityWarning = true

        let displayedSymbols = unavailableSymbols.prefix(8).joined(separator: ", ")
        let remainingCount = max(unavailableSymbols.count - 8, 0)
        let suffix = remainingCount > 0 ? " and \(remainingCount) more" : ""

        let alert = NSAlert()
        alert.messageText = "Some Symbols Are Unavailable"
        alert.informativeText = """
        SF Symbols are provided by macOS at runtime. This Mac does not include \(displayedSymbols)\(suffix). InfraCanvas will use a fallback component icon so boards still render and export correctly.

        Updating macOS can make newer SF Symbols available. You can also choose another symbol name in the inspector.
        """
        alert.addButton(withTitle: "OK")
        alert.alertStyle = .informational
        alert.runModal()
    }

    func selectNode(_ id: DiagramNode.ID?, activateSelectTool: Bool = true) {
        endInspectorTextEditing()
        if let id {
            if let group = group(containing: id) {
                selectGroup(group.id, activateSelectTool: activateSelectTool)
                return
            }

            selectedNodeIDs = [id]
            selectedNodeID = id
        } else {
            selectedNodeIDs = []
            selectedNodeID = nil
        }
        selectedEdgeID = nil
        selectedGroupID = nil

        if id != nil, activateSelectTool {
            activeTool = .select
        }
    }

    func selectNodes(_ ids: Set<DiagramNode.ID>, activateSelectTool: Bool = true) {
        endInspectorTextEditing()
        selectedNodeIDs = ids
        selectedNodeID = primaryNodeID(in: ids)
        selectedEdgeID = nil
        selectedGroupID = group(matching: ids)?.id

        if !ids.isEmpty, activateSelectTool {
            activeTool = .select
        }
    }

    func toggleNodeSelection(_ id: DiagramNode.ID) {
        endInspectorTextEditing()
        let toggledIDs = group(containing: id)?.nodeIDs ?? [id]

        if toggledIDs.isSubset(of: selectedNodeIDs) {
            selectedNodeIDs.subtract(toggledIDs)
        } else {
            selectedNodeIDs.formUnion(toggledIDs)
        }

        selectedNodeID = primaryNodeID(in: selectedNodeIDs)
        selectedEdgeID = nil
        selectedGroupID = group(matching: selectedNodeIDs)?.id
        connectionSourceNodeID = nil

        if !selectedNodeIDs.isEmpty {
            activeTool = .select
        }
    }

    func selectGroup(_ id: DiagramGroup.ID?, activateSelectTool: Bool = true) {
        endInspectorTextEditing()
        guard let id else {
            selectedGroupID = nil
            selectedNodeIDs = []
            selectedNodeID = nil
            selectedEdgeID = nil
            return
        }

        guard let group = board.groups.first(where: { $0.id == id }) else { return }
        selectedGroupID = id
        selectedNodeIDs = group.nodeIDs
        selectedNodeID = nil
        selectedEdgeID = nil
        connectionSourceNodeID = nil

        if activateSelectTool {
            activeTool = .select
        }
    }

    func selectEdge(_ id: DiagramEdge.ID?) {
        endInspectorTextEditing()
        selectedEdgeID = id
        selectedNodeIDs = []
        selectedNodeID = nil
        selectedGroupID = nil
        connectionSourceNodeID = nil

        if id != nil {
            activeTool = .select
        }
    }

    func addNode(from template: ComponentTemplate) {
        registerUndoSnapshot()

        var x = Double(160 - viewportOffset.width) / Double(zoom)
        var y = Double(130 - viewportOffset.height) / Double(zoom)
        if snapToGrid {
            x = snappedValue(x)
            y = snappedValue(y)
        }

        // Stagger slightly if a node already sits right at this insertion point.
        let step = snapToGrid ? gridSize : 28.0
        var attempts = 0
        while attempts < 12,
              board.nodes.contains(where: { abs($0.x - x) < 4 && abs($0.y - y) < 4 }) {
            x += step
            y -= step
            attempts += 1
        }

        let node = DiagramNode(
            title: template.title,
            subtitle: template.subtitle,
            symbolName: template.symbolName,
            x: x,
            y: y,
            width: template.defaultWidth,
            height: template.defaultHeight,
            tint: template.tint,
            category: template.category,
            shape: template.shape,
            fillStyle: template.fillStyle,
            borderStyle: template.borderStyle
        )

        board.nodes.append(node)
        selectedNodeIDs = [node.id]
        selectedNodeID = node.id
        selectedEdgeID = nil
        selectedGroupID = nil
        connectionSourceNodeID = nil
        activeTool = .select
        markDirty()
    }

    func addNode(from template: ComponentTemplate, atWorldPoint point: CGPoint) {
        registerUndoSnapshot()

        let node = DiagramNode(
            title: template.title,
            subtitle: template.subtitle,
            symbolName: template.symbolName,
            x: Double(point.x),
            y: Double(point.y),
            width: template.defaultWidth,
            height: template.defaultHeight,
            tint: template.tint,
            category: template.category,
            shape: template.shape,
            fillStyle: template.fillStyle,
            borderStyle: template.borderStyle
        )

        board.nodes.append(node)
        selectedNodeIDs = [node.id]
        selectedNodeID = node.id
        selectedEdgeID = nil
        selectedGroupID = nil
        connectionSourceNodeID = nil
        activeTool = .select
        markDirty()
    }

    func moveNode(_ id: DiagramNode.ID, byScreenDelta delta: CGSize, registerUndo: Bool = true) {
        let idsToMove = nodeIDsMovedByDraggingNode(id)

        moveNodes(idsToMove, byScreenDelta: delta, registerUndo: registerUndo)
    }

    func moveNodes(_ ids: Set<DiagramNode.ID>, byScreenDelta delta: CGSize, registerUndo: Bool = true) {
        guard !ids.isEmpty else { return }
        let worldDeltaX = Double(delta.width / zoom)
        let worldDeltaY = Double(delta.height / zoom)

        moveNodes(ids, byWorldDelta: CGSize(width: worldDeltaX, height: worldDeltaY), registerUndo: registerUndo)
    }

    @discardableResult
    func moveNodes(
        _ ids: Set<DiagramNode.ID>,
        from originalPositions: [DiagramNode.ID: CGPoint],
        byScreenDelta delta: CGSize,
        snapToGrid shouldSnap: Bool? = nil,
        smartAlign: Bool = false,
        alignmentThreshold: CGFloat = 6,
        registerUndo: Bool = true
    ) -> [AlignmentGuide] {
        guard !ids.isEmpty else { return [] }
        let worldDelta = CGSize(width: Double(delta.width / zoom), height: Double(delta.height / zoom))
        let snapped = shouldSnap ?? snapToGrid
        var effectiveWorldDelta = worldDelta
        var activeGuides: [AlignmentGuide] = []

        if smartAlign {
            let proposedRects: [CGRect] = board.nodes.compactMap { node in
                guard ids.contains(node.id), let origin = originalPositions[node.id] else { return nil }
                return CGRect(
                    x: origin.x + worldDelta.width,
                    y: origin.y + worldDelta.height,
                    width: node.width,
                    height: node.height
                )
            }
            if var movingBounds = proposedRects.first {
                for rect in proposedRects.dropFirst() {
                    movingBounds = movingBounds.union(rect)
                }
                let otherRects = board.nodes.compactMap { node -> CGRect? in
                    ids.contains(node.id) ? nil : node.worldRect
                }
                let alignment = SmartAlignmentEngine.align(
                    movingBounds: movingBounds,
                    against: otherRects,
                    threshold: alignmentThreshold
                )
                activeGuides = alignment.guides

                let alignedX = alignment.guides.contains { $0.axis == .vertical }
                let alignedY = alignment.guides.contains { $0.axis == .horizontal }

                var resolvedDX = Double(worldDelta.width + alignment.snappedDelta.width)
                var resolvedDY = Double(worldDelta.height + alignment.snappedDelta.height)

                if snapped,
                   let primaryID = primaryNodeID(in: ids),
                   let primaryOrigin = originalPositions[primaryID] {
                    if !alignedX {
                        let rawPrimaryX = Double(primaryOrigin.x) + Double(worldDelta.width)
                        resolvedDX = snappedValue(rawPrimaryX) - Double(primaryOrigin.x)
                    }
                    if !alignedY {
                        let rawPrimaryY = Double(primaryOrigin.y) + Double(worldDelta.height)
                        resolvedDY = snappedValue(rawPrimaryY) - Double(primaryOrigin.y)
                    }
                }

                effectiveWorldDelta = CGSize(width: resolvedDX, height: resolvedDY)
            }
        } else if snapped,
           let primaryID = primaryNodeID(in: ids),
           let primaryOrigin = originalPositions[primaryID] {
            let rawPrimaryX = Double(primaryOrigin.x) + Double(worldDelta.width)
            let rawPrimaryY = Double(primaryOrigin.y) + Double(worldDelta.height)
            let snappedPrimaryX = snappedValue(Double(rawPrimaryX))
            let snappedPrimaryY = snappedValue(Double(rawPrimaryY))
            effectiveWorldDelta = CGSize(
                width: snappedPrimaryX - Double(primaryOrigin.x),
                height: snappedPrimaryY - Double(primaryOrigin.y)
            )
        }

        let unlockedIDs = Set(board.nodes.filter { ids.contains($0.id) && !$0.isLocked }.map(\.id))
        guard !unlockedIDs.isEmpty else { return [] }

        if registerUndo {
            registerUndoSnapshot()
        }

        for index in board.nodes.indices where unlockedIDs.contains(board.nodes[index].id) {
            guard let originalPosition = originalPositions[board.nodes[index].id] else { continue }
            board.nodes[index].x = originalPosition.x + Double(effectiveWorldDelta.width)
            board.nodes[index].y = originalPosition.y + Double(effectiveWorldDelta.height)
        }

        markDirty()
        return activeGuides
    }

    func nodeIDsMovedByDraggingNode(_ id: DiagramNode.ID) -> Set<DiagramNode.ID> {
        if selectedNodeIDs.contains(id) {
            selectedNodeIDs
        } else if let group = group(containing: id) {
            group.nodeIDs
        } else {
            [id]
        }
    }

    func positions(for ids: Set<DiagramNode.ID>) -> [DiagramNode.ID: CGPoint] {
        Dictionary(uniqueKeysWithValues: board.nodes.compactMap { node in
            ids.contains(node.id) ? (node.id, node.position) : nil
        })
    }

    func size(for id: DiagramNode.ID) -> CGSize? {
        board.nodes.first(where: { $0.id == id })?.size
    }

    func worldRect(for id: DiagramNode.ID) -> CGRect? {
        board.nodes.first(where: { $0.id == id })?.worldRect
    }

    func resizeNode(
        _ id: DiagramNode.ID,
        from originalRect: CGRect,
        handle: ResizeHandle,
        byScreenDelta delta: CGSize,
        preserveAspectRatio: Bool = false,
        snapToGrid shouldSnap: Bool? = nil,
        registerUndo: Bool = true
    ) {
        guard let index = board.nodes.firstIndex(where: { $0.id == id }),
              !board.nodes[index].isLocked else { return }
        let dx = Double(delta.width / zoom)
        let dy = Double(delta.height / zoom)
        let shouldSnapEdges = shouldSnap ?? snapToGrid

        var minX = Double(originalRect.minX)
        var maxX = Double(originalRect.maxX)
        var minY = Double(originalRect.minY)
        var maxY = Double(originalRect.maxY)

        switch handle {
        case .left, .topLeft, .bottomLeft:
            let rawMinX = Double(originalRect.minX) + dx
            let snappedMinX = shouldSnapEdges ? snappedValue(rawMinX) : rawMinX
            minX = min(snappedMinX, maxX - minimumNodeWidth)
        case .right, .topRight, .bottomRight:
            let rawMaxX = Double(originalRect.maxX) + dx
            let snappedMaxX = shouldSnapEdges ? snappedValue(rawMaxX) : rawMaxX
            maxX = max(snappedMaxX, minX + minimumNodeWidth)
        case .top, .bottom:
            break
        }

        switch handle {
        case .bottom, .bottomLeft, .bottomRight:
            let rawMinY = Double(originalRect.minY) + dy
            let snappedMinY = shouldSnapEdges ? snappedValue(rawMinY) : rawMinY
            minY = min(snappedMinY, maxY - minimumNodeHeight)
        case .top, .topLeft, .topRight:
            let rawMaxY = Double(originalRect.maxY) + dy
            let snappedMaxY = shouldSnapEdges ? snappedValue(rawMaxY) : rawMaxY
            maxY = max(snappedMaxY, minY + minimumNodeHeight)
        case .left, .right:
            break
        }

        var width = max(maxX - minX, minimumNodeWidth)
        var height = max(maxY - minY, minimumNodeHeight)

        if preserveAspectRatio && handle.isCorner {
            let aspectRatio = max(Double(originalRect.width), minimumNodeWidth) / max(Double(originalRect.height), minimumNodeHeight)
            if width / height > aspectRatio {
                height = max(width / aspectRatio, minimumNodeHeight)
                width = height * aspectRatio
            } else {
                width = max(height * aspectRatio, minimumNodeWidth)
                height = width / aspectRatio
            }

            if handle == .topLeft || handle == .bottomLeft {
                minX = Double(originalRect.maxX) - width
            }
            if handle == .bottomLeft || handle == .bottomRight {
                minY = Double(originalRect.maxY) - height
            }
        }

        let current = board.nodes[index]
        guard current.x != minX || current.y != minY || current.width != width || current.height != height else {
            return
        }

        if registerUndo {
            registerUndoSnapshot()
        }

        board.nodes[index].x = minX
        board.nodes[index].y = minY
        board.nodes[index].width = width
        board.nodes[index].height = height
        markDirty()
    }

    func resizeNode(
        _ id: DiagramNode.ID,
        from originalSize: CGSize,
        byScreenDelta delta: CGSize,
        preserveAspectRatio: Bool = false,
        snapToGrid shouldSnap: Bool? = nil,
        registerUndo: Bool = true
    ) {
        let worldDelta = CGSize(width: Double(delta.width / zoom), height: Double(delta.height / zoom))
        resizeNode(
            id,
            to: CGSize(
                width: Double(originalSize.width) + Double(worldDelta.width),
                height: Double(originalSize.height) + Double(worldDelta.height)
            ),
            from: originalSize,
            preserveAspectRatio: preserveAspectRatio,
            snapToGrid: shouldSnap,
            registerUndo: registerUndo
        )
    }

    func resizeNode(
        _ id: DiagramNode.ID,
        to proposedSize: CGSize,
        from originalSize: CGSize? = nil,
        preserveAspectRatio: Bool = false,
        snapToGrid shouldSnap: Bool? = nil,
        registerUndo: Bool = true
    ) {
        guard let index = board.nodes.firstIndex(where: { $0.id == id }) else { return }

        var width = max(Double(proposedSize.width), minimumNodeWidth)
        var height = max(Double(proposedSize.height), minimumNodeHeight)

        if preserveAspectRatio {
            let baselineSize = originalSize ?? board.nodes[index].size
            let aspectRatio = max(Double(baselineSize.width), minimumNodeWidth) / max(Double(baselineSize.height), minimumNodeHeight)

            if width / max(height, minimumNodeHeight) > aspectRatio {
                height = width / aspectRatio
            } else {
                width = height * aspectRatio
            }
        }

        if shouldSnap ?? snapToGrid {
            width = max(snappedValue(width), minimumNodeWidth)
            height = max(snappedValue(height), minimumNodeHeight)
        }

        guard board.nodes[index].width != width || board.nodes[index].height != height else { return }

        if registerUndo {
            registerUndoSnapshot()
        }

        board.nodes[index].width = width
        board.nodes[index].height = height
        markDirty()
    }

    func moveNodes(_ ids: Set<DiagramNode.ID>, byWorldDelta delta: CGSize, registerUndo: Bool = true) {
        let unlockedIDs = Set(board.nodes.filter { ids.contains($0.id) && !$0.isLocked }.map(\.id))
        guard !unlockedIDs.isEmpty else { return }

        if registerUndo {
            registerUndoSnapshot()
        }

        for index in board.nodes.indices where unlockedIDs.contains(board.nodes[index].id) {
            board.nodes[index].x += Double(delta.width)
            board.nodes[index].y += Double(delta.height)
        }

        markDirty()
    }

    func nudgeSelection(_ direction: NudgeDirection, fine: Bool = false) {
        guard !selectedNodeIDs.isEmpty else { return }
        let distance = fine ? 1.0 : gridSize

        switch direction {
        case .left:
            moveNodes(selectedNodeIDs, byWorldDelta: CGSize(width: -distance, height: 0))
        case .right:
            moveNodes(selectedNodeIDs, byWorldDelta: CGSize(width: distance, height: 0))
        case .up:
            moveNodes(selectedNodeIDs, byWorldDelta: CGSize(width: 0, height: distance))
        case .down:
            moveNodes(selectedNodeIDs, byWorldDelta: CGSize(width: 0, height: -distance))
        }
    }

    func bringSelectionForward() {
        guard !selectedNodeIDs.isEmpty else { return }
        registerUndoSnapshot()

        for index in board.nodes.indices.dropLast().reversed() where selectedNodeIDs.contains(board.nodes[index].id) && !selectedNodeIDs.contains(board.nodes[index + 1].id) {
            board.nodes.swapAt(index, index + 1)
        }

        markDirty()
    }

    func sendSelectionBackward() {
        guard !selectedNodeIDs.isEmpty else { return }
        registerUndoSnapshot()

        for index in board.nodes.indices.dropFirst() where selectedNodeIDs.contains(board.nodes[index].id) && !selectedNodeIDs.contains(board.nodes[index - 1].id) {
            board.nodes.swapAt(index, index - 1)
        }

        markDirty()
    }

    func bringSelectionToFront() {
        guard !selectedNodeIDs.isEmpty else { return }
        registerUndoSnapshot()

        let selectedNodes = board.nodes.filter { selectedNodeIDs.contains($0.id) }
        board.nodes.removeAll { selectedNodeIDs.contains($0.id) }
        board.nodes.append(contentsOf: selectedNodes)
        markDirty()
    }

    func sendSelectionToBack() {
        guard !selectedNodeIDs.isEmpty else { return }
        registerUndoSnapshot()

        let selectedNodes = board.nodes.filter { selectedNodeIDs.contains($0.id) }
        board.nodes.removeAll { selectedNodeIDs.contains($0.id) }
        board.nodes.insert(contentsOf: selectedNodes, at: 0)
        markDirty()
    }

    func deleteSelection() {
        if !selectedNodeIDs.isEmpty {
            let deletedIDs = Set(board.nodes.filter { selectedNodeIDs.contains($0.id) && !$0.isLocked }.map(\.id))
            guard !deletedIDs.isEmpty else { return }
            registerUndoSnapshot()

            board.nodes.removeAll { deletedIDs.contains($0.id) }
            board.edges.removeAll { deletedIDs.contains($0.sourceNodeID) || deletedIDs.contains($0.targetNodeID) }
            removeDeletedNodesFromGroups(deletedIDs)
            selectedNodeIDs.subtract(deletedIDs)
            self.selectedNodeID = primaryNodeID(in: selectedNodeIDs)
            selectedGroupID = group(matching: selectedNodeIDs)?.id
            connectionSourceNodeID = nil
            markDirty()
            return
        }

        if let selectedEdgeID {
            registerUndoSnapshot()

            board.edges.removeAll { $0.id == selectedEdgeID }
            self.selectedEdgeID = nil
            markDirty()
        }
    }

    func updateSelectedNode(
        title: String? = nil,
        subtitle: String? = nil,
        notes: String? = nil,
        symbolName: String? = nil,
        tint: NodeTint? = nil,
        shape: NodeShape? = nil,
        fillStyle: NodeFillStyle? = nil,
        borderStyle: NodeBorderStyle? = nil,
        hasShadow: Bool? = nil,
        inspectorTextEdit: InspectorTextEdit? = nil
    ) {
        guard let selectedNodeID, let index = board.nodes.firstIndex(where: { $0.id == selectedNodeID }) else { return }

        updateNode(
            at: index,
            title: title,
            subtitle: subtitle,
            notes: notes,
            symbolName: symbolName,
            tint: tint,
            shape: shape,
            fillStyle: fillStyle,
            borderStyle: borderStyle,
            hasShadow: hasShadow,
            registerUndo: true,
            inspectorTextEdit: inspectorTextEdit
        )
    }

    func updateNode(
        _ id: DiagramNode.ID,
        title: String? = nil,
        subtitle: String? = nil,
        notes: String? = nil,
        symbolName: String? = nil,
        tint: NodeTint? = nil,
        shape: NodeShape? = nil,
        fillStyle: NodeFillStyle? = nil,
        borderStyle: NodeBorderStyle? = nil,
        hasShadow: Bool? = nil
    ) {
        guard let index = board.nodes.firstIndex(where: { $0.id == id }) else { return }
        updateNode(
            at: index,
            title: title,
            subtitle: subtitle,
            notes: notes,
            symbolName: symbolName,
            tint: tint,
            shape: shape,
            fillStyle: fillStyle,
            borderStyle: borderStyle,
            hasShadow: hasShadow,
            registerUndo: true
        )
    }

    func updateSelectedNodes(
        tint: NodeTint? = nil,
        symbolName: String? = nil,
        shape: NodeShape? = nil,
        fillStyle: NodeFillStyle? = nil,
        borderStyle: NodeBorderStyle? = nil,
        hasShadow: Bool? = nil
    ) {
        guard !selectedNodeIDs.isEmpty else { return }
        guard tint != nil || symbolName != nil || shape != nil || fillStyle != nil || borderStyle != nil || hasShadow != nil else { return }

        registerUndoSnapshot()

        for index in board.nodes.indices where selectedNodeIDs.contains(board.nodes[index].id) {
            updateNode(
                at: index,
                symbolName: symbolName,
                tint: tint,
                shape: shape,
                fillStyle: fillStyle,
                borderStyle: borderStyle,
                hasShadow: hasShadow,
                registerUndo: false
            )
        }
    }

    func updateSelectedNodeGeometry(x: Double? = nil, y: Double? = nil, width: Double? = nil, height: Double? = nil) {
        guard let selectedNodeID, let index = board.nodes.firstIndex(where: { $0.id == selectedNodeID }) else { return }

        let targetX = x ?? board.nodes[index].x
        let targetY = y ?? board.nodes[index].y
        let targetW = max(width ?? board.nodes[index].width, minimumNodeWidth)
        let targetH = max(height ?? board.nodes[index].height, minimumNodeHeight)

        guard board.nodes[index].x != targetX
            || board.nodes[index].y != targetY
            || board.nodes[index].width != targetW
            || board.nodes[index].height != targetH else {
            return
        }

        registerUndoSnapshot()
        board.nodes[index].x = targetX
        board.nodes[index].y = targetY
        board.nodes[index].width = targetW
        board.nodes[index].height = targetH
        markDirty()
    }

    func matchSelectedNodesSize(_ axis: DistributionAxis) {
        guard selectedNodeIDs.count >= 2 else { return }
        let selectedIndexes = board.nodes.indices.filter { selectedNodeIDs.contains(board.nodes[$0].id) }
        guard let primaryIndex = selectedIndexes.first else { return }

        registerUndoSnapshot()
        switch axis {
        case .horizontal:
            let targetWidth = board.nodes[primaryIndex].width
            for index in selectedIndexes {
                board.nodes[index].width = targetWidth
            }
        case .vertical:
            let targetHeight = board.nodes[primaryIndex].height
            for index in selectedIndexes {
                board.nodes[index].height = targetHeight
            }
        }
        markDirty()
    }

    private func updateNode(
        at index: Array<DiagramNode>.Index,
        title: String? = nil,
        subtitle: String? = nil,
        notes: String? = nil,
        symbolName: String? = nil,
        tint: NodeTint? = nil,
        shape: NodeShape? = nil,
        fillStyle: NodeFillStyle? = nil,
        borderStyle: NodeBorderStyle? = nil,
        hasShadow: Bool? = nil,
        registerUndo: Bool = false,
        inspectorTextEdit: InspectorTextEdit? = nil
    ) {
        let node = board.nodes[index]
        guard title.map({ $0 != node.title }) ?? false
            || subtitle.map({ $0 != node.subtitle }) ?? false
            || notes.map({ $0 != node.notes }) ?? false
            || symbolName.map({ $0 != node.symbolName }) ?? false
            || tint.map({ $0 != node.tint }) ?? false
            || shape.map({ $0 != node.shape }) ?? false
            || fillStyle.map({ $0 != node.fillStyle }) ?? false
            || borderStyle.map({ $0 != node.borderStyle }) ?? false
            || hasShadow.map({ $0 != node.hasShadow }) ?? false else { return }

        if registerUndo {
            registerUndoSnapshot(for: inspectorTextEdit)
        }

        if let title { board.nodes[index].title = title }
        if let subtitle { board.nodes[index].subtitle = subtitle }
        if let notes { board.nodes[index].notes = notes }
        if let symbolName { board.nodes[index].symbolName = symbolName }
        if let tint { board.nodes[index].tint = tint }
        if let shape { board.nodes[index].shape = shape }
        if let fillStyle { board.nodes[index].fillStyle = fillStyle }
        if let borderStyle { board.nodes[index].borderStyle = borderStyle }
        if let hasShadow { board.nodes[index].hasShadow = hasShadow }
        markDirty()
    }

    func updateSelectedEdge(
        label: String? = nil,
        showsLabel: Bool? = nil,
        hasArrow: Bool? = nil,
        startArrow: ConnectorArrowStyle? = nil,
        endArrow: ConnectorArrowStyle? = nil,
        style: ConnectorStyle? = nil,
        kind: ConnectorKind? = nil,
        inspectorTextEdit: InspectorTextEdit? = nil
    ) {
        guard let selectedEdgeID, let index = board.edges.firstIndex(where: { $0.id == selectedEdgeID }) else { return }

        updateEdge(
            at: index,
            label: label,
            showsLabel: showsLabel,
            hasArrow: hasArrow,
            startArrow: startArrow,
            endArrow: endArrow,
            style: style,
            kind: kind,
            registerUndo: true,
            inspectorTextEdit: inspectorTextEdit
        )
    }

    func updateEdge(
        _ id: DiagramEdge.ID,
        label: String? = nil,
        showsLabel: Bool? = nil,
        hasArrow: Bool? = nil,
        startArrow: ConnectorArrowStyle? = nil,
        endArrow: ConnectorArrowStyle? = nil,
        style: ConnectorStyle? = nil,
        kind: ConnectorKind? = nil
    ) {
        guard let index = board.edges.firstIndex(where: { $0.id == id }) else { return }
        updateEdge(
            at: index,
            label: label,
            showsLabel: showsLabel,
            hasArrow: hasArrow,
            startArrow: startArrow,
            endArrow: endArrow,
            style: style,
            kind: kind,
            registerUndo: true
        )
    }

    func reverseSelectedEdge() {
        guard let selectedEdgeID else { return }
        reverseEdge(selectedEdgeID)
    }

    func reverseEdge(_ id: DiagramEdge.ID) {
        guard let index = board.edges.firstIndex(where: { $0.id == id }) else { return }
        registerUndoSnapshot()

        let oldSource = board.edges[index].sourceNodeID
        board.edges[index].sourceNodeID = board.edges[index].targetNodeID
        board.edges[index].targetNodeID = oldSource

        if var manual = board.edges[index].manualRoute {
            let oldSourceSide = manual.sourceSide
            manual.sourceSide = manual.targetSide
            manual.targetSide = oldSourceSide
            manual.waypoints.reverse()
            board.edges[index].manualRoute = manual
        }
        markDirty()
    }

    func setManualRoute(_ route: ManualConnectorRoute?, for edgeID: DiagramEdge.ID, registerUndo: Bool = true) {
        guard let index = board.edges.firstIndex(where: { $0.id == edgeID }),
              board.edges[index].manualRoute != route else {
            return
        }

        if registerUndo {
            registerUndoSnapshot()
        }
        board.edges[index].manualRoute = route
        markDirty()
    }

    func moveManualWaypoint(
        for edgeID: DiagramEdge.ID,
        at index: Int,
        to point: CGPoint,
        snapToGrid shouldSnap: Bool,
        registerUndo: Bool = true
    ) {
        guard let edgeIndex = board.edges.firstIndex(where: { $0.id == edgeID }),
              var route = board.edges[edgeIndex].manualRoute,
              route.waypoints.indices.contains(index) else {
            return
        }

        let adjustedPoint: CGPoint
        if shouldSnap {
            adjustedPoint = CGPoint(
                x: (point.x / gridSize).rounded() * gridSize,
                y: (point.y / gridSize).rounded() * gridSize
            )
        } else {
            adjustedPoint = point
        }
        guard route.waypoints[index].point != adjustedPoint else { return }

        if registerUndo {
            registerUndoSnapshot()
        }
        route.waypoints[index] = DiagramPoint(adjustedPoint)
        board.edges[edgeIndex].manualRoute = route
        markDirty()
    }

    func removeManualWaypoint(for edgeID: DiagramEdge.ID, at index: Int) {
        guard let edgeIndex = board.edges.firstIndex(where: { $0.id == edgeID }),
              var route = board.edges[edgeIndex].manualRoute,
              route.waypoints.indices.contains(index) else {
            return
        }

        registerUndoSnapshot()
        route.waypoints.remove(at: index)
        board.edges[edgeIndex].manualRoute = route.waypoints.isEmpty ? nil : route
        markDirty()
    }

    func updateSelectedGroup(name: String? = nil, tint: NodeTint? = nil, showsFrame: Bool? = nil, inspectorTextEdit: InspectorTextEdit? = nil) {
        guard let selectedGroupID else { return }
        updateGroup(selectedGroupID, name: name, tint: tint, showsFrame: showsFrame, inspectorTextEdit: inspectorTextEdit)
    }

    func updateGroup(_ id: DiagramGroup.ID, name: String? = nil, tint: NodeTint? = nil, showsFrame: Bool? = nil, inspectorTextEdit: InspectorTextEdit? = nil) {
        guard let index = board.groups.firstIndex(where: { $0.id == id }) else { return }
        let group = board.groups[index]
        guard name.map({ $0 != group.name }) ?? false
            || tint.map({ $0 != group.tint }) ?? false
            || showsFrame.map({ $0 != group.showsFrame }) ?? false else { return }
        registerUndoSnapshot(for: inspectorTextEdit)

        if let name { board.groups[index].name = name }
        if let tint { board.groups[index].tint = tint }
        if let showsFrame { board.groups[index].showsFrame = showsFrame }
        markDirty()
    }

    private func updateEdge(
        at index: Array<DiagramEdge>.Index,
        label: String? = nil,
        showsLabel: Bool? = nil,
        hasArrow: Bool? = nil,
        startArrow: ConnectorArrowStyle? = nil,
        endArrow: ConnectorArrowStyle? = nil,
        style: ConnectorStyle? = nil,
        kind: ConnectorKind? = nil,
        registerUndo: Bool = false,
        inspectorTextEdit: InspectorTextEdit? = nil
    ) {
        let edge = board.edges[index]
        let resolvedEndArrow = endArrow ?? hasArrow.map { $0 ? ConnectorArrowStyle.filled : .none }
        guard label.map({ $0 != edge.label }) ?? false
            || showsLabel.map({ $0 != edge.showsLabel }) ?? false
            || startArrow.map({ $0 != edge.startArrow }) ?? false
            || resolvedEndArrow.map({ $0 != edge.endArrow }) ?? false
            || style.map({ $0 != edge.style }) ?? false
            || kind.map({ $0 != edge.kind }) ?? false else { return }

        if registerUndo {
            registerUndoSnapshot(for: inspectorTextEdit)
        }

        if let label { board.edges[index].label = label }
        if let showsLabel { board.edges[index].showsLabel = showsLabel }
        if let startArrow { board.edges[index].startArrow = startArrow }
        if let resolvedEndArrow { board.edges[index].endArrow = resolvedEndArrow }
        if let style { board.edges[index].style = style }
        if let kind { board.edges[index].kind = kind }
        markDirty()
    }

    func handleConnectClick(on nodeID: DiagramNode.ID) {
        selectedEdgeID = nil

        guard let sourceNodeID = connectionSourceNodeID else {
            connectionSourceNodeID = nodeID
            selectedNodeIDs = [nodeID]
            selectedNodeID = nodeID
            return
        }

        if sourceNodeID == nodeID {
            connectionSourceNodeID = nil
            selectedNodeIDs = [nodeID]
            selectedNodeID = nodeID
            selectedGroupID = nil
            return
        }

        connectNodes(sourceID: sourceNodeID, targetID: nodeID, label: "relates to")
        activeTool = .select
    }

    func cancelPendingConnection() {
        connectionSourceNodeID = nil
    }

    func startConnection(from nodeID: DiagramNode.ID) {
        guard board.nodes.contains(where: { $0.id == nodeID }) else { return }

        selectedEdgeID = nil
        selectedGroupID = nil
        selectedNodeIDs = [nodeID]
        selectedNodeID = nodeID
        connectionSourceNodeID = nodeID
        activeTool = .connect
    }

    func connectSelectedNodes(label: String = "relates to", style: ConnectorStyle = .orthogonal, kind: ConnectorKind? = nil) {
        guard canConnectSelectedNodes else { return }

        let selectedNodesInBoardOrder = board.nodes.filter { selectedNodeIDs.contains($0.id) }
        guard selectedNodesInBoardOrder.count == 2 else { return }
        let connectorKind = kind ?? activeConnectorKind

        connectNodes(
            sourceID: selectedNodesInBoardOrder[0].id,
            targetID: selectedNodesInBoardOrder[1].id,
            label: label,
            style: style,
            kind: connectorKind
        )
        activeTool = .select
    }

    @discardableResult
    func connectNodes(
        sourceID: DiagramNode.ID,
        targetID: DiagramNode.ID,
        label: String = "relates to",
        style: ConnectorStyle = .orthogonal,
        kind: ConnectorKind? = nil
    ) -> DiagramEdge.ID? {
        guard sourceID != targetID,
              board.nodes.contains(where: { $0.id == sourceID }),
              board.nodes.contains(where: { $0.id == targetID }) else {
            return nil
        }

        if let existingEdge = board.edges.first(where: { $0.sourceNodeID == sourceID && $0.targetNodeID == targetID }) {
            selectedEdgeID = existingEdge.id
            selectedNodeID = nil
            selectedNodeIDs = []
            selectedGroupID = nil
            connectionSourceNodeID = nil
            return existingEdge.id
        }

        registerUndoSnapshot()

        let edge = DiagramEdge(sourceNodeID: sourceID, targetNodeID: targetID, label: label, style: style, kind: kind ?? activeConnectorKind)
        board.edges.append(edge)
        selectedEdgeID = edge.id
        selectedNodeID = nil
        selectedNodeIDs = []
        selectedGroupID = nil
        connectionSourceNodeID = nil
        markDirty()
        return edge.id
    }

    func pan(by delta: CGSize) {
        viewportOffset.width += delta.width
        viewportOffset.height += delta.height
    }

    func panViewportToCenter(worldPoint: CGPoint, viewportSize overrideSize: CGSize? = nil) {
        let size = effectiveViewportSize(overrideSize)
        viewportOffset = CGSize(
            width: size.width / 2 - worldPoint.x * zoom,
            height: size.height / 2 - worldPoint.y * zoom
        )
    }

    func setZoom(_ newZoom: CGFloat, anchoredAt anchor: CGPoint? = nil) {
        let oldZoom = zoom
        let clampedZoom = min(max(newZoom, minimumZoom), maximumZoom)
        guard clampedZoom != oldZoom else { return }

        if let anchor {
            let worldX = (anchor.x - viewportOffset.width) / oldZoom
            let worldY = (anchor.y - viewportOffset.height) / oldZoom

            viewportOffset.width = anchor.x - worldX * clampedZoom
            viewportOffset.height = anchor.y - worldY * clampedZoom
        }

        zoom = clampedZoom
    }

    func zoomIn() {
        setZoom(zoom * 1.12)
    }

    func zoomOut() {
        setZoom(zoom / 1.12)
    }

    func resetViewport() {
        viewportOffset = CGSize(width: 40, height: 40)
        zoom = 1
    }

    func zoomToFit(viewportSize overrideSize: CGSize? = nil, padding: CGFloat = 64) {
        let size = effectiveViewportSize(overrideSize)
        guard !board.nodes.isEmpty else {
            resetViewport()
            return
        }

        let routes = routeCache.routes(for: board)
        var targetBounds = bounds(for: board.nodes)
        for route in routes.values {
            for point in route.points {
                targetBounds = targetBounds.union(CGRect(x: point.x, y: point.y, width: 1, height: 1))
            }
        }

        zoomToWorldBounds(targetBounds, viewportSize: size, padding: padding, maxTargetZoom: 1.0)
    }

    func zoomToSelection(viewportSize overrideSize: CGSize? = nil, padding: CGFloat = 80) {
        let size = effectiveViewportSize(overrideSize)

        if !selectedNodeIDs.isEmpty {
            let nodes = selectedNodes
            guard !nodes.isEmpty else { return }
            zoomToWorldBounds(bounds(for: nodes), viewportSize: size, padding: padding, maxTargetZoom: min(maximumZoom, 1.5))
            return
        }

        if let selectedEdge {
            let endpointNodes = board.nodes.filter {
                $0.id == selectedEdge.sourceNodeID || $0.id == selectedEdge.targetNodeID
            }
            guard !endpointNodes.isEmpty else { return }
            var targetBounds = bounds(for: endpointNodes)
            if let route = routeCache.route(for: selectedEdge.id, in: board) {
                for point in route.points {
                    targetBounds = targetBounds.union(CGRect(x: point.x, y: point.y, width: 1, height: 1))
                }
            }
            zoomToWorldBounds(targetBounds, viewportSize: size, padding: padding, maxTargetZoom: min(maximumZoom, 1.5))
            return
        }

        zoomToFit(viewportSize: size, padding: padding)
    }

    private func effectiveViewportSize(_ overrideSize: CGSize?) -> CGSize {
        let candidate = overrideSize ?? viewportSize
        return CGSize(width: max(candidate.width, 200), height: max(candidate.height, 200))
    }

    private func zoomToWorldBounds(_ targetBounds: CGRect, viewportSize size: CGSize, padding: CGFloat, maxTargetZoom: CGFloat) {
        guard !targetBounds.isNull, !targetBounds.isEmpty else {
            resetViewport()
            return
        }

        let availableWidth = max(size.width - padding * 2, 120)
        let availableHeight = max(size.height - padding * 2, 120)
        let fitZoom = min(availableWidth / max(targetBounds.width, 1), availableHeight / max(targetBounds.height, 1))
        let targetZoom = min(max(fitZoom, minimumZoom), min(maximumZoom, maxTargetZoom))

        viewportOffset = CGSize(
            width: size.width / 2 - targetBounds.midX * targetZoom,
            height: size.height / 2 - targetBounds.midY * targetZoom
        )
        zoom = targetZoom
    }

    func alignSelectedNodes(_ alignment: NodeAlignment) {
        guard selectedNodeIDs.count >= 2 else { return }
        let selectedIndexes = board.nodes.indices.filter { selectedNodeIDs.contains(board.nodes[$0].id) && !board.nodes[$0].isLocked }
        guard selectedIndexes.count >= 2 else { return }
        registerUndoSnapshot()

        switch alignment {
        case .left:
            let target = selectedIndexes.map { board.nodes[$0].x }.min() ?? 0
            for index in selectedIndexes {
                board.nodes[index].x = target
            }
        case .horizontalCenter:
            let target = selectedIndexes.map { board.nodes[$0].x + board.nodes[$0].width / 2 }.reduce(0, +) / Double(selectedIndexes.count)
            for index in selectedIndexes {
                board.nodes[index].x = target - board.nodes[index].width / 2
            }
        case .right:
            let target = selectedIndexes.map { board.nodes[$0].x + board.nodes[$0].width }.max() ?? 0
            for index in selectedIndexes {
                board.nodes[index].x = target - board.nodes[index].width
            }
        case .top:
            let target = selectedIndexes.map { board.nodes[$0].y }.min() ?? 0
            for index in selectedIndexes {
                board.nodes[index].y = target
            }
        case .verticalMiddle:
            let target = selectedIndexes.map { board.nodes[$0].y + board.nodes[$0].height / 2 }.reduce(0, +) / Double(selectedIndexes.count)
            for index in selectedIndexes {
                board.nodes[index].y = target - board.nodes[index].height / 2
            }
        case .bottom:
            let target = selectedIndexes.map { board.nodes[$0].y + board.nodes[$0].height }.max() ?? 0
            for index in selectedIndexes {
                board.nodes[index].y = target - board.nodes[index].height
            }
        }

        markDirty()
    }

    func duplicateSelection() {
        duplicateNodes(selectedNodeIDs)
    }

    func duplicateNode(_ id: DiagramNode.ID) {
        let idsToDuplicate = group(containing: id)?.nodeIDs ?? [id]
        duplicateNodes(idsToDuplicate)
    }

    func copySelection(to pasteboard: NSPasteboard = .general) {
        transferSelection(to: pasteboard, cutting: false)
    }

    func cutSelection(to pasteboard: NSPasteboard = .general) {
        transferSelection(to: pasteboard, cutting: true)
    }

    private func transferSelection(to pasteboard: NSPasteboard, cutting: Bool) {
        do {
            try transferSelection(cutting: cutting) { data in
                let item = NSPasteboardItem()
                guard item.setData(data, forType: .infraCanvasSelection) else { return false }
                pasteboard.clearContents()
                return pasteboard.writeObjects([item])
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = cutting ? "Couldn’t cut the selection" : "Couldn’t copy the selection"
            alert.informativeText = "The selection couldn’t be placed on the clipboard. Your board is unchanged."
            alert.runModal()
        }
    }

    /// Finish encoding and writing synchronously before registering any destructive edit.
    func transferSelection(cutting: Bool, write: (Data) -> Bool) throws {
        guard let payload = clipboardPayloadForSelection() else { return }
        let data = try JSONEncoder().encode(payload)
        guard write(data) else { throw ClipboardError.writeFailed }
        if cutting { deleteSelection() }
    }

    func pasteSelection(from pasteboard: NSPasteboard = .general, atWorldPoint point: CGPoint? = nil) {
        guard let payload = clipboardPayload(from: pasteboard) else { return }
        paste(payload, atWorldPoint: point)
    }

    func canPasteSelection(from pasteboard: NSPasteboard) -> Bool {
        clipboardPayload(from: pasteboard) != nil
    }

    func groupSelectedNodes() {
        guard canGroupSelectedNodes else { return }

        let existingGroupedIDs = Set(board.groups.flatMap(\.nodeIDs))
        guard selectedNodeIDs.isDisjoint(with: existingGroupedIDs) else { return }
        registerUndoSnapshot()

        let groupNumber = board.groups.count + 1
        let group = DiagramGroup(name: "Group \(groupNumber)", nodeIDs: selectedNodeIDs)
        board.groups.append(group)
        selectGroup(group.id)
        markDirty()
    }

    func ungroupSelection() {
        guard let selectedGroupID else { return }
        registerUndoSnapshot()

        board.groups.removeAll { $0.id == selectedGroupID }
        self.selectedGroupID = nil
        selectedNodeID = primaryNodeID(in: selectedNodeIDs)
        markDirty()
    }

    func distributeSelectedNodes(_ axis: DistributionAxis) {
        guard selectedNodeIDs.count >= 3 else { return }
        let selectedIndexes = board.nodes.indices.filter { selectedNodeIDs.contains(board.nodes[$0].id) && !board.nodes[$0].isLocked }
        guard selectedIndexes.count >= 3 else { return }
        registerUndoSnapshot()

        switch axis {
        case .horizontal:
            let sortedIndexes = selectedIndexes.sorted {
                if board.nodes[$0].x == board.nodes[$1].x {
                    return $0 < $1
                }
                return board.nodes[$0].x < board.nodes[$1].x
            }
            guard let firstIndex = sortedIndexes.first, let lastIndex = sortedIndexes.last else { return }
            let interiorIndexes = sortedIndexes.dropFirst().dropLast()
            let availableSpan = board.nodes[lastIndex].x - (board.nodes[firstIndex].x + board.nodes[firstIndex].width)
            let interiorWidth = interiorIndexes.reduce(0.0) { $0 + board.nodes[$1].width }
            let gap = (availableSpan - interiorWidth) / Double(sortedIndexes.count - 1)

            var cursor = board.nodes[firstIndex].x + board.nodes[firstIndex].width + gap
            for index in interiorIndexes {
                board.nodes[index].x = cursor
                cursor += board.nodes[index].width + gap
            }
        case .vertical:
            let sortedIndexes = selectedIndexes.sorted {
                if board.nodes[$0].y == board.nodes[$1].y {
                    return $0 < $1
                }
                return board.nodes[$0].y < board.nodes[$1].y
            }
            guard let firstIndex = sortedIndexes.first, let lastIndex = sortedIndexes.last else { return }
            let interiorIndexes = sortedIndexes.dropFirst().dropLast()
            let availableSpan = board.nodes[lastIndex].y - (board.nodes[firstIndex].y + board.nodes[firstIndex].height)
            let interiorHeight = interiorIndexes.reduce(0.0) { $0 + board.nodes[$1].height }
            let gap = (availableSpan - interiorHeight) / Double(sortedIndexes.count - 1)

            var cursor = board.nodes[firstIndex].y + board.nodes[firstIndex].height + gap
            for index in interiorIndexes {
                board.nodes[index].y = cursor
                cursor += board.nodes[index].height + gap
            }
        }

        markDirty()
    }

    func newBoard() {
        guard confirmDiscardingUnsavedChangesIfNeeded() else { return }

        board = .blank
        pages = [BoardPage(from: board, pageName: "Page 1")]
        activePageIndex = 0
        savedPagesSnapshot = pages
        fileURL = nil
        refreshDirtyState()
        clearHistory()
        resetInteractionState()
        resetViewport()
    }

    func save() {
        do {
            if let fileURL {
                try save(to: fileURL)
            } else {
                saveAs()
            }
        } catch {
            presentFileError(error)
        }
    }

    func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.infraCanvasDocument]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = suggestedFileName
        panel.title = "Save Board"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try save(to: normalizedDocumentURL(url), updatingBoardNameFromURL: true)
        } catch {
            presentFileError(error)
        }
    }

    func exportPNG() {
        export(format: .png)
    }

    func exportPDF() {
        export(format: .pdf)
    }

    func exportSVG() {
        export(format: .svg)
    }

    func exportPNG(to url: URL, options: BoardExportOptions = BoardExportOptions()) throws {
        let targetURL = normalizedExportURL(url, for: .png)
        let renderer = exportRenderer(options: options, selectionOnly: options.selectionOnly)
        try withSecurityScopedAccess(to: targetURL) {
            try renderer.writePNG(to: targetURL)
        }
    }

    func exportPDF(to url: URL, options: BoardExportOptions = BoardExportOptions()) throws {
        let targetURL = normalizedExportURL(url, for: .pdf)
        let renderer = exportRenderer(options: options, selectionOnly: options.selectionOnly)
        try withSecurityScopedAccess(to: targetURL) {
            try renderer.writePDF(to: targetURL)
        }
    }

    func exportSVG(to url: URL, options: BoardExportOptions = BoardExportOptions()) throws {
        let targetURL = normalizedExportURL(url, for: .svg)
        let renderer = exportRenderer(options: options, selectionOnly: options.selectionOnly)
        try withSecurityScopedAccess(to: targetURL) {
            try renderer.writeSVG(to: targetURL)
        }
    }

    func copyAsPNG(
        selectionOnly: Bool = false,
        options: BoardExportOptions = BoardExportOptions(backgroundMode: .transparent),
        to pasteboard: NSPasteboard = .general
    ) {
        let renderer = exportRenderer(options: options, selectionOnly: selectionOnly)
        guard !renderer.board.nodes.isEmpty else { return }

        do {
            let pngData = try renderer.pngData()
            pasteboard.clearContents()
            pasteboard.setData(pngData, forType: .png)
            if let image = NSImage(data: pngData), let tiffData = image.tiffRepresentation {
                pasteboard.setData(tiffData, forType: .tiff)
            }
        } catch {
            presentFileError(error)
        }
    }

    func copyAsSVG(
        selectionOnly: Bool = false,
        options: BoardExportOptions = BoardExportOptions(backgroundMode: .transparent),
        to pasteboard: NSPasteboard = .general
    ) {
        let renderer = exportRenderer(options: options, selectionOnly: selectionOnly)
        guard !renderer.board.nodes.isEmpty else { return }

        let svgString = renderer.svgString()
        guard let svgData = svgString.data(using: .utf8) else { return }

        pasteboard.clearContents()
        pasteboard.setData(svgData, forType: NSPasteboard.PasteboardType(UTType.svg.identifier))
        pasteboard.setString(svgString, forType: .string)
    }

    private func exportRenderer(options: BoardExportOptions, selectionOnly: Bool) -> BoardExportRenderer {
        let snapshot = boardForExport(selectionOnly: selectionOnly)
        // A selection can remove obstacles and parallel edges, so route it independently.
        return BoardExportRenderer(board: snapshot, options: options,
                                   routes: selectionOnly ? nil : routeCache.routes(for: snapshot))
    }

    func boardForExport(selectionOnly: Bool) -> Board {
        guard selectionOnly, !selectedNodeIDs.isEmpty else { return board }

        var snapshot = board
        snapshot.nodes.removeAll { !selectedNodeIDs.contains($0.id) }
        snapshot.edges.removeAll {
            !selectedNodeIDs.contains($0.sourceNodeID) || !selectedNodeIDs.contains($0.targetNodeID)
        }
        snapshot.groups.removeAll { !$0.nodeIDs.isSubset(of: selectedNodeIDs) }
        return snapshot
    }

    func openBoard() {
        guard confirmDiscardingUnsavedChangesIfNeeded() else { return }

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.infraCanvasDocument]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Open Board"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try loadUserSelectedBoard(from: url)
        } catch {
            presentFileError(error)
        }
    }

    func openBoard(from url: URL) {
        guard url.isFileURL else { return }
        guard confirmDiscardingUnsavedChangesIfNeeded() else { return }

        do {
            try loadUserSelectedBoard(from: url)
        } catch {
            presentFileError(error)
        }
    }

    func save(to url: URL, updatingBoardNameFromURL: Bool = false) throws {
        let targetURL = normalizedDocumentURL(url)
        syncActivePage()
        var boardToSave = board
        if updatingBoardNameFromURL {
            boardToSave.name = boardName(from: targetURL)
        }

        let pagesToSave = pages
        let document = BoardDocument(
            board: boardToSave,
            pages: pagesToSave,
            activePageIndex: activePageIndex
        )
        try BoardDocumentValidator.validate(document)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let data = try encoder.encode(document)
        try withSecurityScopedAccess(to: targetURL) {
            try data.write(to: targetURL, options: .atomic)
        }

        board = boardToSave
        savedPagesSnapshot = pagesToSave
        fileURL = targetURL
        endInspectorTextEditing()
        refreshDirtyState()
        lastFileError = nil
    }

    func load(from url: URL) throws {
        let data = try withSecurityScopedAccess(to: url) {
            try Data(contentsOf: url)
        }
        let document: BoardDocument
        do {
            document = try JSONDecoder().decode(BoardDocument.self, from: data)
        } catch is DecodingError {
            throw BoardDocumentValidator.Failure.unreadable
        }
        try BoardDocumentValidator.validate(document)

        let loadedPages: [BoardPage]
        let loadedIndex: Int
        if let documentPages = document.pages, !documentPages.isEmpty {
            loadedPages = documentPages
            loadedIndex = document.activePageIndex ?? 0
        } else {
            loadedPages = [BoardPage(from: document.board, pageName: "Page 1")]
            loadedIndex = 0
        }

        pages = loadedPages
        activePageIndex = loadedIndex
        board = loadedPages[loadedIndex].asBoard(documentName: document.board.name)
        savedPagesSnapshot = loadedPages
        fileURL = url
        refreshDirtyState()
        lastFileError = nil
        clearHistory()
        resetInteractionState()
        resetViewport()
    }

    private func loadUserSelectedBoard(from url: URL) throws {
        try load(from: url)
    }

    private func withSecurityScopedAccess<T>(to url: URL, perform work: () throws -> T) rethrows -> T {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        return try work()
    }

    private var suggestedFileName: String {
        let trimmedName = board.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(trimmedName.isEmpty ? "Untitled Board" : trimmedName).infracanvas"
    }

    private func boardName(from url: URL) -> String {
        let filename = url.deletingPathExtension().lastPathComponent
        let trimmedName = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? "Untitled Board" : trimmedName
    }

    private func historySnapshot(actionName: String? = nil) -> BoardHistoryState {
        syncActivePage()
        return BoardHistoryState(
            actionName: actionName,
            importedZoom: actionName == nil ? nil : zoom,
            importedOffset: actionName == nil ? nil : viewportOffset,
            pages: pages,
            activePageIndex: activePageIndex,
            selectedNodeID: selectedNodeID,
            selectedNodeIDs: selectedNodeIDs,
            selectedEdgeID: selectedEdgeID,
            selectedGroupID: selectedGroupID,
            connectionSourceNodeID: connectionSourceNodeID,
            activeTool: activeTool
        )
    }

    private func restore(_ state: BoardHistoryState) {
        terraformReceipt = nil
        pages = state.pages
        activePageIndex = min(max(state.activePageIndex, 0), max(state.pages.count - 1, 0))
        board = pages[activePageIndex].asBoard(documentName: board.name)
        selectedNodeID = state.selectedNodeID
        selectedNodeIDs = state.selectedNodeIDs
        selectedEdgeID = state.selectedEdgeID
        selectedGroupID = state.selectedGroupID
        connectionSourceNodeID = state.connectionSourceNodeID
        activeTool = state.activeTool
        if let previousZoom = state.importedZoom, let offset = state.importedOffset {
            zoom = previousZoom
            viewportOffset = offset
        }
        refreshDirtyState()
    }

    private func registerUndoSnapshot(for inspectorTextEdit: InspectorTextEdit? = nil, actionName: String? = nil) {
        if let inspectorTextEdit, activeInspectorTextEdit == inspectorTextEdit { return }
        activeInspectorTextEdit = inspectorTextEdit
        let snapshot = historySnapshot(actionName: actionName)
        guard undoStack.last != snapshot else { return }

        undoStack.append(snapshot)
        trimHistoryStack(&undoStack)
        redoStack.removeAll()
        updateHistoryAvailability()
    }

    private func clearHistory() {
        documentSession = UUID()
        endInspectorTextEditing()
        undoStack.removeAll()
        redoStack.removeAll()
        updateHistoryAvailability()
    }

    private func trimHistoryStack(_ stack: inout [BoardHistoryState]) {
        if stack.count > maximumHistoryDepth {
            stack.removeFirst(stack.count - maximumHistoryDepth)
        }
    }

    private func updateHistoryAvailability() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func normalizedDocumentURL(_ url: URL) -> URL {
        guard url.pathExtension.isEmpty else { return url }
        return url.appendingPathExtension("infracanvas")
    }

    private func export(format: BoardExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(exportFileBaseName).\(format.fileExtension)"
        panel.title = "Export \(format.title)"

        var initialOptions = lastExportOptions
        if selectedNodeIDs.isEmpty {
            initialOptions.selectionOnly = false
        }
        let accessory = ExportOptionsAccessoryController(
            format: format,
            hasSelection: !selectedNodeIDs.isEmpty,
            initialOptions: initialOptions
        )
        panel.accessoryView = accessory.view

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let chosenOptions = accessory.options
        lastExportOptions = chosenOptions

        do {
            switch format {
            case .png:
                try exportPNG(to: url, options: chosenOptions)
            case .pdf:
                try exportPDF(to: url, options: chosenOptions)
            case .svg:
                try exportSVG(to: url, options: chosenOptions)
            }
            lastFileError = nil
        } catch {
            presentFileError(error)
        }
    }

    private var exportFileBaseName: String {
        let trimmedName = board.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? "Untitled Board" : trimmedName
    }

    private func normalizedExportURL(_ url: URL, for format: BoardExportFormat) -> URL {
        guard url.pathExtension.isEmpty else { return url }
        return url.appendingPathExtension(format.fileExtension)
    }

    private func markDirty() {
        refreshDirtyState()
    }

    private func refreshDirtyState() {
        syncActivePage()
        // The active board mirrors a page. Navigating or changing the file name
        // does not change the persisted page contents.
        isDirty = pages != savedPagesSnapshot
    }

    private func resetInteractionState() {
        terraformReceipt = nil
        selectedNodeIDs = []
        selectedNodeID = nil
        selectedEdgeID = nil
        selectedGroupID = nil
        connectionSourceNodeID = nil
        activeTool = .select
    }

    private func primaryNodeID(in ids: Set<DiagramNode.ID>) -> DiagramNode.ID? {
        board.nodes.first { ids.contains($0.id) }?.id
    }

    private func snappedValue(_ value: Double) -> Double {
        guard gridSize > 0 else { return value }
        return (value / gridSize).rounded() * gridSize
    }

    private func group(containing nodeID: DiagramNode.ID) -> DiagramGroup? {
        board.groups.first { $0.nodeIDs.contains(nodeID) }
    }

    private func group(matching nodeIDs: Set<DiagramNode.ID>) -> DiagramGroup? {
        board.groups.first { $0.nodeIDs == nodeIDs }
    }

    private func removeDeletedNodesFromGroups(_ deletedIDs: Set<DiagramNode.ID>) {
        for index in board.groups.indices {
            board.groups[index].nodeIDs.subtract(deletedIDs)
        }

        board.groups.removeAll { $0.nodeIDs.count < 2 }
    }

    private func clipboardPayloadForSelection() -> InfraCanvasClipboardPayload? {
        guard !selectedNodeIDs.isEmpty else { return nil }

        let nodes = board.nodes.filter { selectedNodeIDs.contains($0.id) }
        guard !nodes.isEmpty else { return nil }

        let edges = board.edges.filter { edge in
            selectedNodeIDs.contains(edge.sourceNodeID) && selectedNodeIDs.contains(edge.targetNodeID)
        }
        let groups = board.groups.filter { group in
            group.nodeIDs.isSubset(of: selectedNodeIDs)
        }

        return InfraCanvasClipboardPayload(nodes: nodes, edges: edges, groups: groups)
    }

    private func clipboardPayload(from pasteboard: NSPasteboard) -> InfraCanvasClipboardPayload? {
        guard let data = pasteboard.data(forType: .infraCanvasSelection) else { return nil }
        guard let payload = try? JSONDecoder().decode(InfraCanvasClipboardPayload.self, from: data) else { return nil }
        guard !payload.nodes.isEmpty,
              (try? BoardDocumentValidator.validate(nodes: payload.nodes, edges: payload.edges, groups: payload.groups)) != nil
        else { return nil }
        return payload
    }

    private func paste(_ payload: InfraCanvasClipboardPayload, atWorldPoint point: CGPoint?, registerUndo: Bool = true) {
        guard !payload.nodes.isEmpty else { return }
        if registerUndo { registerUndoSnapshot() }

        let payloadBounds = bounds(for: payload.nodes)
        let fallbackOffset = CGSize(width: 28, height: 28)
        let offset: CGSize
        if let point {
            offset = CGSize(width: point.x - payloadBounds.minX, height: point.y - payloadBounds.minY)
        } else {
            offset = fallbackOffset
        }

        var idMap: [DiagramNode.ID: DiagramNode.ID] = [:]
        var pastedNodes: [DiagramNode] = []

        for node in payload.nodes {
            var pastedNode = node
            let newID = UUID()
            pastedNode.id = newID
            pastedNode.x += Double(offset.width)
            pastedNode.y += Double(offset.height)
            idMap[node.id] = newID
            pastedNodes.append(pastedNode)
        }

        let pastedEdges = payload.edges.compactMap { edge -> DiagramEdge? in
            guard let sourceID = idMap[edge.sourceNodeID], let targetID = idMap[edge.targetNodeID] else { return nil }
            return DiagramEdge(
                sourceNodeID: sourceID,
                targetNodeID: targetID,
                label: edge.label,
                showsLabel: edge.showsLabel,
                startArrow: edge.startArrow,
                endArrow: edge.endArrow,
                style: edge.style,
                kind: edge.kind,
                manualRoute: translatedManualRoute(edge.manualRoute, by: offset)
            )
        }

        let pastedGroups = payload.groups.compactMap { group -> DiagramGroup? in
            let mappedIDs = Set(group.nodeIDs.compactMap { idMap[$0] })
            guard mappedIDs.count == group.nodeIDs.count, mappedIDs.count >= 2 else { return nil }
            return DiagramGroup(name: group.name, nodeIDs: mappedIDs, tint: group.tint, showsFrame: group.showsFrame)
        }

        board.nodes.append(contentsOf: pastedNodes)
        board.edges.append(contentsOf: pastedEdges)
        board.groups.append(contentsOf: pastedGroups)

        let pastedIDs = Set(pastedNodes.map(\.id))
        if let onlyGroup = pastedGroups.first, pastedGroups.count == 1, onlyGroup.nodeIDs == pastedIDs {
            selectGroup(onlyGroup.id)
        } else {
            selectNodes(pastedIDs)
        }

        activeTool = .select
        markDirty()
    }

    private func bounds(for nodes: [DiagramNode]) -> CGRect {
        guard var bounds = nodes.first?.worldRect else { return .zero }

        for node in nodes.dropFirst() {
            bounds = bounds.union(node.worldRect)
        }

        return bounds
    }

    private func duplicateNodes(_ ids: Set<DiagramNode.ID>) {
        guard !ids.isEmpty else { return }

        let shouldPreserveGroup = group(matching: ids) != nil
        let offset = 28.0
        var idMap: [DiagramNode.ID: DiagramNode.ID] = [:]
        var duplicatedNodes: [DiagramNode] = []

        for node in board.nodes where ids.contains(node.id) {
            var duplicate = node
            let newID = UUID()
            duplicate.id = newID
            duplicate.title = nextDuplicateTitle(for: node.title)
            duplicate.x += offset
            duplicate.y += offset
            idMap[node.id] = newID
            duplicatedNodes.append(duplicate)
        }

        guard !duplicatedNodes.isEmpty else { return }
        registerUndoSnapshot()

        let duplicatedEdges = board.edges.compactMap { edge -> DiagramEdge? in
            guard let sourceID = idMap[edge.sourceNodeID], let targetID = idMap[edge.targetNodeID] else { return nil }
            return DiagramEdge(
                sourceNodeID: sourceID,
                targetNodeID: targetID,
                label: edge.label,
                showsLabel: edge.showsLabel,
                startArrow: edge.startArrow,
                endArrow: edge.endArrow,
                style: edge.style,
                kind: edge.kind,
                manualRoute: translatedManualRoute(edge.manualRoute, by: CGSize(width: offset, height: offset))
            )
        }

        board.nodes.append(contentsOf: duplicatedNodes)
        board.edges.append(contentsOf: duplicatedEdges)

        let duplicatedIDs = Set(duplicatedNodes.map(\.id))
        if shouldPreserveGroup, duplicatedIDs.count >= 2 {
            let groupNumber = board.groups.count + 1
            let group = DiagramGroup(name: "Group \(groupNumber)", nodeIDs: duplicatedIDs)
            board.groups.append(group)
            selectGroup(group.id)
        } else {
            selectNodes(duplicatedIDs)
        }

        markDirty()
    }

    private func nextDuplicateTitle(for title: String) -> String {
        let candidate = "\(title) Copy"
        let existingTitles = Set(board.nodes.map(\.title))
        guard existingTitles.contains(candidate) else { return candidate }

        var index = 2
        while existingTitles.contains("\(candidate) \(index)") {
            index += 1
        }
        return "\(candidate) \(index)"
    }

    private func translatedManualRoute(_ route: ManualConnectorRoute?, by offset: CGSize) -> ManualConnectorRoute? {
        route.map { route in
            ManualConnectorRoute(
                sourceSide: route.sourceSide,
                targetSide: route.targetSide,
                waypoints: route.waypoints.map { point in
                    DiagramPoint(CGPoint(x: point.x + offset.width, y: point.y + offset.height))
                }
            )
        }
    }

    func confirmDiscardingUnsavedChangesIfNeeded() -> Bool {
        guard isDirty else { return true }

        let alert = NSAlert()
        alert.messageText = "Save changes to \(board.name)?"
        alert.informativeText = "Your changes will be lost if you continue without saving."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            save()
            return !isDirty
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func presentFileError(_ error: Error) {
        lastFileError = error.localizedDescription

        let alert = NSAlert(error: error)
        if let exportError = error as? BoardExportError {
            alert.messageText = "Unable to export diagram"
            alert.informativeText = exportError.localizedDescription
        } else {
            alert.messageText = "InfraCanvas could not complete the file operation."
        }
        alert.runModal()
    }
}

enum InspectorTextEdit: Hashable {
    enum NodeField: Hashable {
        case title
        case subtitle
        case symbolName
        case notes
    }

    case node(DiagramNode.ID, NodeField)
    case edgeLabel(DiagramEdge.ID)
    case groupName(DiagramGroup.ID)
}

enum NodeAlignment {
    case left
    case horizontalCenter
    case right
    case top
    case verticalMiddle
    case bottom
}

enum DistributionAxis {
    case horizontal
    case vertical
}

enum NudgeDirection {
    case left
    case right
    case up
    case down
}

private enum ClipboardError: Error { case writeFailed }

private struct InfraCanvasClipboardPayload: Codable {
    var nodes: [DiagramNode]
    var edges: [DiagramEdge]
    var groups: [DiagramGroup]
}

private struct BoardHistoryState: Equatable {
    var actionName: String?
    var importedZoom: CGFloat?
    var importedOffset: CGSize?
    var pages: [BoardPage]
    var activePageIndex: Int
    var selectedNodeID: DiagramNode.ID?
    var selectedNodeIDs: Set<DiagramNode.ID>
    var selectedEdgeID: DiagramEdge.ID?
    var selectedGroupID: DiagramGroup.ID?
    var connectionSourceNodeID: DiagramNode.ID?
    var activeTool: CanvasTool
}

private extension NSPasteboard.PasteboardType {
    static let infraCanvasSelection = NSPasteboard.PasteboardType("com.andrewbacon.infracanvas.selection")
}

private extension DiagramNode {
    var worldRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

extension Board {
    static var blank: Board {
        Board(name: "Untitled Board", nodes: [], edges: [])
    }

    static let starterSolutionMap: Board = {
        let stakeholders = DiagramNode(title: "Stakeholders", subtitle: "People affected or accountable", symbolName: "person.3", x: 60, y: 80, width: 210, height: 94, tint: .purple, category: .people)
        let needs = DiagramNode(title: "Needs & Outcomes", subtitle: "Goals, pain points, success criteria", symbolName: "target", x: 60, y: 230, width: 210, height: 94, tint: .green, category: .general)
        let experience = DiagramNode(title: "Experience", subtitle: "App, portal, service, or workflow", symbolName: "app.connected.to.app.below.fill", x: 340, y: 80, width: 230, height: 94, tint: .blue, category: .service)
        let process = DiagramNode(title: "Process", subtitle: "Rules, decisions, handoffs", symbolName: "arrow.triangle.branch", x: 340, y: 230, width: 230, height: 94, tint: .green, category: .process)
        let identity = DiagramNode(title: "Identity & Access", subtitle: "Users, roles, auth, permissions", symbolName: "person.badge.shield.checkmark", x: 650, y: 30, width: 230, height: 94, tint: .purple, category: .identity)
        let security = DiagramNode(title: "Security & Policy", subtitle: "Controls, audit, compliance", symbolName: "lock.shield", x: 650, y: 160, width: 230, height: 94, tint: .red, category: .security)
        let network = DiagramNode(title: "Network Boundary", subtitle: "Trust zones and traffic paths", symbolName: "network", x: 650, y: 290, width: 230, height: 94, tint: .green, category: .network)
        let integration = DiagramNode(title: "Integration Layer", subtitle: "APIs, events, automations", symbolName: "curlybraces.square", x: 960, y: 80, width: 230, height: 94, tint: .blue, category: .cloud)
        let data = DiagramNode(title: "Data & State", subtitle: "Records, files, logs, metrics", symbolName: "cylinder.split.1x2", x: 960, y: 230, width: 230, height: 94, tint: .orange, category: .data)
        let operations = DiagramNode(title: "Operations", subtitle: "Monitoring, support, runbooks", symbolName: "waveform.path.ecg", x: 1260, y: 80, width: 220, height: 94, tint: .orange, category: .service)
        let constraints = DiagramNode(title: "Constraints", subtitle: "Cost, time, risk, platform limits", symbolName: "exclamationmark.triangle", x: 1260, y: 230, width: 220, height: 94, tint: .red, category: .general)
        let roadmap = DiagramNode(title: "Roadmap", subtitle: "Milestones, phases, next steps", symbolName: "flag", x: 960, y: 420, width: 230, height: 94, tint: .green, category: .process)

        return Board(
            name: "Solution Map",
            nodes: [
                stakeholders,
                needs,
                experience,
                process,
                identity,
                security,
                network,
                integration,
                data,
                operations,
                constraints,
                roadmap
            ],
            edges: [
                DiagramEdge(sourceNodeID: stakeholders.id, targetNodeID: needs.id, label: "define"),
                DiagramEdge(sourceNodeID: needs.id, targetNodeID: experience.id, label: "shape"),
                DiagramEdge(sourceNodeID: experience.id, targetNodeID: process.id, label: "triggers"),
                DiagramEdge(sourceNodeID: process.id, targetNodeID: integration.id, label: "orchestrates"),
                DiagramEdge(sourceNodeID: integration.id, targetNodeID: data.id, label: "reads/writes"),
                DiagramEdge(sourceNodeID: identity.id, targetNodeID: experience.id, label: "authorizes"),
                DiagramEdge(sourceNodeID: security.id, targetNodeID: identity.id, label: "governs"),
                DiagramEdge(sourceNodeID: security.id, targetNodeID: data.id, label: "protects"),
                DiagramEdge(sourceNodeID: network.id, targetNodeID: integration.id, label: "routes"),
                DiagramEdge(sourceNodeID: data.id, targetNodeID: operations.id, label: "signals"),
                DiagramEdge(sourceNodeID: constraints.id, targetNodeID: roadmap.id, label: "prioritize"),
                DiagramEdge(sourceNodeID: operations.id, targetNodeID: roadmap.id, label: "improves")
            ],
            groups: [
                DiagramGroup(name: "Discovery", nodeIDs: [stakeholders.id, needs.id]),
                DiagramGroup(name: "Solution Core", nodeIDs: [experience.id, process.id, integration.id, data.id]),
                DiagramGroup(name: "Controls", nodeIDs: [identity.id, security.id, network.id]),
                DiagramGroup(name: "Delivery", nodeIDs: [operations.id, constraints.id, roadmap.id])
            ]
        )
    }()
}

extension UTType {
    static var infraCanvasDocument: UTType {
        UTType("com.andrewbacon.infracanvas") ?? .json
    }
}
