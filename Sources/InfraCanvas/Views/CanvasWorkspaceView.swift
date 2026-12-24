import SwiftUI

struct CanvasWorkspaceView: View {
    @EnvironmentObject private var boardStore: BoardStore

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                CanvasRepresentable(boardStore: boardStore)
                    .background(Color(nsColor: .textBackgroundColor))

                if boardStore.board.nodes.isEmpty {
                    EmptyCanvasPrompt()
                }
            }
            .overlay(alignment: .topLeading) {
                ViewportBadge()
                    .padding(14)
            }
            .overlay(alignment: .topTrailing) {
                if boardStore.isFindBarPresented {
                    CanvasFindBar()
                        .padding(14)
                }
            }

            PageTabBarView()
        }
        .navigationTitle(boardStore.documentTitle)
    }
}

private struct EmptyCanvasPrompt: View {
    @EnvironmentObject private var boardStore: BoardStore

    var body: some View {
        VStack(spacing: 12) {
            Text("Empty Canvas")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Drag components from the catalog, or jump straight into a starter diagram.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    boardStore.isShowingTemplateGallery = true
                } label: {
                    Label("Start from Template", systemImage: "square.grid.2x2")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    boardStore.isShowingMermaidImport = true
                } label: {
                    Label("Import Mermaid", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct CanvasFindBar: View {
    @EnvironmentObject private var boardStore: BoardStore
    @State private var query = ""
    @State private var currentMatchIndex = 0

    private var matches: [DiagramNode.ID] {
        boardStore.matchingNodeIDs(for: query)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Find component, note, or data...", text: $query)
                .textFieldStyle(.plain)
                .frame(width: 210)
                .onSubmit {
                    jumpToMatch(delta: 1)
                }
                .onChange(of: query) { _, _ in
                    currentMatchIndex = 0
                    if let first = matches.first {
                        boardStore.focusNode(first)
                    }
                }

            if !query.isEmpty {
                Text(matches.isEmpty ? "0" : "\(min(currentMatchIndex + 1, matches.count))/\(matches.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button {
                    jumpToMatch(delta: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .disabled(matches.isEmpty)

                Button {
                    jumpToMatch(delta: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .disabled(matches.isEmpty)
            }

            Button {
                boardStore.isFindBarPresented = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
        )
    }

    private func jumpToMatch(delta: Int) {
        let list = matches
        guard !list.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + delta + list.count) % list.count
        boardStore.focusNode(list[currentMatchIndex])
    }
}

private struct ViewportBadge: View {
    @State private var showingNotices = false
    @EnvironmentObject private var boardStore: BoardStore

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: boardStore.activeTool.symbolName)
            Text(statusText)
            Divider()
                .frame(height: 14)
            Text(boardStore.zoom, format: .percent.precision(.fractionLength(0)))
            if let receipt = boardStore.terraformReceipt {
                Text(receipt.status)
                    .task(id: receipt.id) {
                        try? await Task.sleep(for: .seconds(10))
                        if !Task.isCancelled && !showingNotices && boardStore.terraformReceipt?.id == receipt.id {
                            boardStore.terraformReceipt = nil
                        }
                    }
                if receipt.hasWarnings {
                    Button { showingNotices = true } label: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Review Terraform import diagnostics")
                    .popover(isPresented: $showingNotices) {
                        ScrollView { Text(receipt.details).textSelection(.enabled).padding() }
                            .frame(width: 340, height: 180)
                            .onDisappear { boardStore.terraformReceipt = nil }
                    }
                }
            }
        }
        .font(.system(.caption, design: .rounded).weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private var statusText: String {
        if boardStore.activeTool == .connect, boardStore.connectionSourceNodeID != nil {
            return "\(boardStore.activeConnectorKind.title): Choose Target"
        }

        if boardStore.activeTool == .connect {
            return "Connect: \(boardStore.activeConnectorKind.title)"
        }

        return boardStore.activeTool.title
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var boardStore: BoardStore

    func makeNSView(context: Context) -> InfraCanvasNSView {
        let view = InfraCanvasNSView(boardStore: boardStore)
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: InfraCanvasNSView, context: Context) {
        nsView.boardStore = boardStore
        nsView.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(boardStore: boardStore)
    }

    final class Coordinator {
        var boardStore: BoardStore

        init(boardStore: BoardStore) {
            self.boardStore = boardStore
        }
    }
}

final class InfraCanvasNSView: NSView, NSTextFieldDelegate {
    weak var coordinator: CanvasRepresentable.Coordinator?
    var boardStore: BoardStore {
        didSet {
            coordinator?.boardStore = boardStore
        }
    }

    private var dragState: DragState?
    private var trackingAreaReference: NSTrackingArea?
    private var contextNodeID: DiagramNode.ID?
    private var contextEdgeID: DiagramEdge.ID?
    private var contextCanvasPoint: CGPoint?

    private var hoveredNodeID: DiagramNode.ID?
    private var hoveredPort: (nodeID: DiagramNode.ID, side: ConnectorAnchorSide)?
    private var hoveredResizeHandle: ResizeHandle?
    private var hoveredWaypoint: (edgeID: DiagramEdge.ID, index: Int)?
    private var isHoveringMinimap = false
    private var isSpacePanning = false
    private var activeAlignmentGuides: [AlignmentGuide] = []
    private var dropPreview: DropTemplatePreview?

    private var inlineEditorField: NSTextField?
    private var inlineEditTarget: InlineEditTarget?
    private var isCancellingInlineEdit = false

    init(boardStore: BoardStore) {
        self.boardStore = boardStore
        super.init(frame: .zero)
        wantsLayer = true
        registerForDraggedTypes([.string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        if isSpacePanning {
            isSpacePanning = false
            updateCursor()
        }
        return super.resignFirstResponder()
    }

    override func layout() {
        super.layout()
        boardStore.viewportSize = bounds.size
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let trackingAreaReference {
            removeTrackingArea(trackingAreaReference)
        }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(trackingArea)
        trackingAreaReference = trackingArea
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()

        if boardStore.board.backgroundStyle == .grid {
            drawGrid(in: bounds)
        }

        if let context = NSGraphicsContext.current?.cgContext {
            let routes = boardStore.routeCache.routes(for: boardStore.board)
            let backingScale = window?.backingScaleFactor ?? 2
            let liveConnection: LiveConnectionPreview?
            if case .connectPort(let sourceNodeID, let sourceSide, let currentWorldPoint, let targetNodeID, let targetSide) = dragState,
               let sourceNode = boardStore.board.nodes.first(where: { $0.id == sourceNodeID }) {
                let startPoint = sourceSide.anchorPoint(in: worldRect(for: sourceNode))
                let endPoint: CGPoint
                if let targetNodeID,
                   let targetSide,
                   let targetNode = boardStore.board.nodes.first(where: { $0.id == targetNodeID }) {
                    endPoint = targetSide.anchorPoint(in: worldRect(for: targetNode))
                } else {
                    endPoint = currentWorldPoint
                }
                liveConnection = LiveConnectionPreview(
                    startWorldPoint: startPoint,
                    endWorldPoint: endPoint,
                    kind: boardStore.activeConnectorKind,
                    targetNodeID: targetNodeID,
                    targetSide: targetSide
                )
            } else {
                liveConnection = nil
            }

            let overlay = BoardRenderOverlayState(
                selectedNodeIDs: boardStore.selectedNodeIDs,
                primarySelectedNodeID: boardStore.selectedNode?.id,
                selectedEdgeID: boardStore.selectedEdgeID,
                selectedGroupID: boardStore.selectedGroupID,
                connectionSourceNodeID: boardStore.connectionSourceNodeID,
                hoveredNodeID: hoveredNodeID,
                hoveredPort: hoveredPort,
                hoveredResizeHandle: hoveredResizeHandle,
                liveConnection: liveConnection,
                alignmentGuides: activeAlignmentGuides,
                dropPreview: dropPreview,
                isInteractiveCanvas: true,
                viewportZoom: boardStore.zoom,
                symbolRenderScale: max(boardStore.zoom, 1) * backingScale
            )

            context.saveGState()
            context.translateBy(x: boardStore.viewportOffset.width, y: boardStore.viewportOffset.height)
            context.scaleBy(x: boardStore.zoom, y: boardStore.zoom)
            BoardRenderer.drawBoard(boardStore.board, routes: routes, overlay: overlay, in: context)
            context.restoreGState()
        }

        drawMarqueeSelection()
        drawMinimap()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        commitInlineEditIfNeeded()
        window?.makeFirstResponder(self)

        let location = convert(event.locationInWindow, from: nil)
        contextNodeID = nil
        contextEdgeID = nil
        contextCanvasPoint = location

        if let hitNode = node(at: location) {
            contextNodeID = hitNode.id
            if !boardStore.selectedNodeIDs.contains(hitNode.id) {
                boardStore.selectNode(hitNode.id)
            }
            needsDisplay = true
            return componentMenu(for: hitNode)
        }

        if let hitEdge = edge(at: location) {
            contextEdgeID = hitEdge.id
            boardStore.selectEdge(hitEdge.id)
            needsDisplay = true
            return connectorMenu()
        }

        return canvasMenu()
    }

    override func mouseMoved(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        updateHoverState(at: location)
    }

    override func mouseExited(with event: NSEvent) {
        let hadHover = hoveredNodeID != nil || hoveredPort != nil || hoveredResizeHandle != nil || hoveredWaypoint != nil || isHoveringMinimap
        hoveredNodeID = nil
        hoveredPort = nil
        hoveredResizeHandle = nil
        hoveredWaypoint = nil
        isHoveringMinimap = false
        NSCursor.arrow.set()
        if hadHover {
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        commitInlineEditIfNeeded()
        window?.makeFirstResponder(self)

        let location = convert(event.locationInWindow, from: nil)

        if let metrics = minimapMetrics(), metrics.panelRect.contains(location) {
            boardStore.panViewportToCenter(worldPoint: metrics.worldPoint(for: location), viewportSize: bounds.size)
            dragState = .minimap
            NSCursor.closedHand.set()
            needsDisplay = true
            return
        }

        if isSpacePanning || boardStore.activeTool == .pan {
            dragState = .canvas(lastPoint: location)
            NSCursor.closedHand.set()
            return
        }

        let hitNode = node(at: location)
        let isExtendingSelection = event.modifierFlags.contains(.shift)

        if boardStore.activeTool == .connect {
            if let hitNode {
                boardStore.handleConnectClick(on: hitNode.id)
            } else {
                boardStore.cancelPendingConnection()
                boardStore.selectNode(nil, activateSelectTool: false)
            }
            dragState = nil
            needsDisplay = true
            return
        }

        if boardStore.activeTool == .select, event.clickCount == 2 {
            if let hitNode {
                boardStore.selectNode(hitNode.id)
                beginInlineEdit(for: hitNode, at: location)
                dragState = nil
                needsDisplay = true
                return
            }
            if let hitEdge = edge(at: location) {
                boardStore.selectEdge(hitEdge.id)
                beginInlineEdit(for: hitEdge)
                dragState = nil
                needsDisplay = true
                return
            }
        }

        if boardStore.activeTool == .select,
           let resizeHit = resizeHandle(at: location),
           let originalRect = boardStore.worldRect(for: resizeHit.node.id) {
            boardStore.selectNode(resizeHit.node.id)
            dragState = .resize(
                id: resizeHit.node.id,
                handle: resizeHit.handle,
                startPoint: location,
                originalRect: originalRect,
                hasRegisteredUndo: false
            )
            needsDisplay = true
            return
        }

        if boardStore.activeTool == .select,
           let portHit = connectionPort(at: location) {
            dragState = .connectPort(
                sourceNodeID: portHit.nodeID,
                sourceSide: portHit.side,
                currentWorldPoint: worldPoint(from: location),
                targetNodeID: nil,
                targetSide: nil
            )
            NSCursor.crosshair.set()
            needsDisplay = true
            return
        }

        if boardStore.activeTool == .select,
           let handle = manualWaypointHandle(at: location) {
            boardStore.selectEdge(handle.edgeID)
            dragState = .connectorWaypoint(
                edgeID: handle.edgeID,
                index: handle.index,
                hasRegisteredUndo: false
            )
            needsDisplay = true
            return
        }

        if let hitNode, boardStore.activeTool == .select {
            if isExtendingSelection {
                boardStore.toggleNodeSelection(hitNode.id)
                dragState = nil
                needsDisplay = true
                return
            }

            if !boardStore.selectedNodeIDs.contains(hitNode.id) {
                boardStore.selectNode(hitNode.id)
            }
            let movingIDs = boardStore.nodeIDsMovedByDraggingNode(hitNode.id)
            dragState = .node(
                id: hitNode.id,
                startPoint: location,
                movingIDs: movingIDs,
                originalPositions: boardStore.positions(for: movingIDs),
                hasRegisteredUndo: false
            )
        } else if boardStore.activeTool == .select, let hitEdge = edge(at: location) {
            boardStore.selectEdge(hitEdge.id)
            dragState = nil
        } else if boardStore.activeTool == .select {
            let initialSelection = isExtendingSelection ? boardStore.selectedNodeIDs : []
            if !isExtendingSelection {
                boardStore.selectNode(nil)
            }
            dragState = .marquee(origin: location, current: location, initialSelection: initialSelection)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)

        switch dragState {
        case .minimap:
            if let metrics = minimapMetrics() {
                boardStore.panViewportToCenter(worldPoint: metrics.worldPoint(for: location), viewportSize: bounds.size)
                needsDisplay = true
            }
        case .node(let id, let startPoint, let movingIDs, let originalPositions, let hasRegisteredUndo):
            let delta = CGSize(width: location.x - startPoint.x, height: location.y - startPoint.y)
            if !hasRegisteredUndo, delta != .zero {
                boardStore.beginUndoableAction()
                dragState = .node(
                    id: id,
                    startPoint: startPoint,
                    movingIDs: movingIDs,
                    originalPositions: originalPositions,
                    hasRegisteredUndo: true
                )
            }
            let bypassSnapping = event.modifierFlags.contains(.option)
            let shouldSnap = boardStore.snapToGrid && !bypassSnapping
            let smartAlign = !bypassSnapping
            let threshold = 6 / max(boardStore.zoom, 0.25)
            activeAlignmentGuides = boardStore.moveNodes(
                movingIDs,
                from: originalPositions,
                byScreenDelta: delta,
                snapToGrid: shouldSnap,
                smartAlign: smartAlign,
                alignmentThreshold: threshold,
                registerUndo: false
            )
            needsDisplay = true
        case .resize(let id, let handle, let startPoint, let originalRect, let hasRegisteredUndo):
            let delta = CGSize(width: location.x - startPoint.x, height: location.y - startPoint.y)
            if !hasRegisteredUndo, delta != .zero {
                boardStore.beginUndoableAction()
                dragState = .resize(
                    id: id,
                    handle: handle,
                    startPoint: startPoint,
                    originalRect: originalRect,
                    hasRegisteredUndo: true
                )
            }
            let shouldSnap = boardStore.snapToGrid && !event.modifierFlags.contains(.option)
            let preserveAspectRatio = event.modifierFlags.contains(.shift)
            boardStore.resizeNode(
                id,
                from: originalRect,
                handle: handle,
                byScreenDelta: delta,
                preserveAspectRatio: preserveAspectRatio,
                snapToGrid: shouldSnap,
                registerUndo: false
            )
            needsDisplay = true
        case .connectPort(let sourceNodeID, let sourceSide, _, _, _):
            let currentWorld = worldPoint(from: location)
            let target = connectionTarget(at: location, excluding: sourceNodeID)
            dragState = .connectPort(
                sourceNodeID: sourceNodeID,
                sourceSide: sourceSide,
                currentWorldPoint: currentWorld,
                targetNodeID: target?.nodeID,
                targetSide: target?.side
            )
            needsDisplay = true
        case .connectorWaypoint(let edgeID, let index, let hasRegisteredUndo):
            if !hasRegisteredUndo {
                boardStore.beginUndoableAction()
                dragState = .connectorWaypoint(edgeID: edgeID, index: index, hasRegisteredUndo: true)
            }
            let shouldSnap = boardStore.snapToGrid && !event.modifierFlags.contains(.option)
            boardStore.moveManualWaypoint(
                for: edgeID,
                at: index,
                to: worldPoint(from: location),
                snapToGrid: shouldSnap,
                registerUndo: false
            )
            needsDisplay = true
        case .canvas(let lastPoint):
            let delta = CGSize(width: location.x - lastPoint.x, height: location.y - lastPoint.y)
            boardStore.pan(by: delta)
            dragState = .canvas(lastPoint: location)
            needsDisplay = true
        case .marquee(let origin, _, let initialSelection):
            dragState = .marquee(origin: origin, current: location, initialSelection: initialSelection)
            needsDisplay = true
        case nil:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)

        switch dragState {
        case .marquee(let origin, let current, let initialSelection):
            let selectionRect = normalizedRect(from: origin, to: current)
            if selectionRect.width > 3 || selectionRect.height > 3 {
                let selectedIDs = nodeIDs(in: selectionRect).union(initialSelection)
                boardStore.selectNodes(selectedIDs)
            } else if initialSelection.isEmpty {
                boardStore.selectNode(nil)
            }
            needsDisplay = true
        case .connectPort(let sourceNodeID, _, _, let targetNodeID, _):
            if let targetNodeID, targetNodeID != sourceNodeID {
                boardStore.connectNodes(sourceID: sourceNodeID, targetID: targetNodeID)
            }
            needsDisplay = true
        case .node:
            if !activeAlignmentGuides.isEmpty {
                activeAlignmentGuides = []
                needsDisplay = true
            }
        default:
            break
        }

        dragState = nil
        updateHoverState(at: location)
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseDown(with: event)
            return
        }
        commitInlineEditIfNeeded()
        window?.makeFirstResponder(self)
        let location = convert(event.locationInWindow, from: nil)
        dragState = .canvas(lastPoint: location)
        NSCursor.closedHand.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2, case .canvas(let lastPoint) = dragState else {
            super.otherMouseDragged(with: event)
            return
        }
        let location = convert(event.locationInWindow, from: nil)
        let delta = CGSize(width: location.x - lastPoint.x, height: location.y - lastPoint.y)
        boardStore.pan(by: delta)
        dragState = .canvas(lastPoint: location)
        needsDisplay = true
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseUp(with: event)
            return
        }
        dragState = nil
        let location = convert(event.locationInWindow, from: nil)
        updateHoverState(at: location)
    }

    override func scrollWheel(with event: NSEvent) {
        commitInlineEditIfNeeded()
        let location = convert(event.locationInWindow, from: nil)

        if shouldZoom(with: event) {
            let zoomFactor = scrollZoomFactor(for: event)
            boardStore.setZoom(boardStore.zoom * zoomFactor, anchoredAt: location)
        } else {
            boardStore.pan(by: CGSize(width: -event.scrollingDeltaX, height: -event.scrollingDeltaY))
        }

        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        commitInlineEditIfNeeded()
        let location = convert(event.locationInWindow, from: nil)
        boardStore.setZoom(boardStore.zoom * (1 + event.magnification), anchoredAt: location)
        needsDisplay = true
    }

    private func shouldZoom(with event: NSEvent) -> Bool {
        event.modifierFlags.contains(.option) || !event.hasPreciseScrollingDeltas
    }

    private func scrollZoomFactor(for event: NSEvent) -> CGFloat {
        let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.01 : 0.08
        let scaledDelta = event.scrollingDeltaY * sensitivity
        return 1 + max(min(scaledDelta, 0.18), -0.18)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 {
            if !isSpacePanning {
                isSpacePanning = true
                updateCursor()
            }
            return
        }

        if event.keyCode == 53 {
            boardStore.handleEscape()
            needsDisplay = true
            return
        }

        if event.keyCode == 51 || event.keyCode == 117 {
            boardStore.deleteSelection()
            needsDisplay = true
            return
        }

        if handleToolShortcut(event) {
            needsDisplay = true
            updateCursor()
            return
        }

        if handleArrowKey(event) {
            needsDisplay = true
            return
        }

        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49, isSpacePanning {
            isSpacePanning = false
            updateCursor()
            return
        }
        super.keyUp(with: event)
    }

    private func handleToolShortcut(_ event: NSEvent) -> Bool {
        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard event.modifierFlags.intersection(disallowedModifiers).isEmpty else {
            return false
        }

        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v":
            boardStore.activeTool = .select
            return true
        case "h":
            boardStore.activeTool = .pan
            return true
        case "c":
            boardStore.activeTool = .connect
            return true
        default:
            return false
        }
    }

    // MARK: - Drag and Drop from Palette

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateDropPreview(for: sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateDropPreview(for: sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if dropPreview != nil {
            dropPreview = nil
            needsDisplay = true
        }
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        if dropPreview != nil {
            dropPreview = nil
            needsDisplay = true
        }
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer {
            dropPreview = nil
            needsDisplay = true
        }

        guard let template = draggedTemplate(from: sender) else {
            return false
        }

        let origin = dropWorldOrigin(for: sender)
        boardStore.addNode(from: template, atWorldPoint: origin)
        window?.makeFirstResponder(self)
        return true
    }

    private func updateDropPreview(for sender: any NSDraggingInfo) -> NSDragOperation {
        guard let template = draggedTemplate(from: sender) else {
            if dropPreview != nil {
                dropPreview = nil
                needsDisplay = true
            }
            return []
        }

        let origin = dropWorldOrigin(for: sender)
        dropPreview = DropTemplatePreview(template: template, worldOrigin: origin)
        needsDisplay = true
        return .copy
    }

    private func draggedTemplate(from sender: any NSDraggingInfo) -> ComponentTemplate? {
        guard let string = sender.draggingPasteboard.string(forType: .string) else {
            return nil
        }
        return ComponentTemplate.fromDragString(string)
    }

    private func dropWorldOrigin(for sender: any NSDraggingInfo) -> CGPoint {
        let screenPoint = convert(sender.draggingLocation, from: nil)
        let center = worldPoint(from: screenPoint)
        let template = draggedTemplate(from: sender)
        let halfW = (template?.defaultWidth ?? 180) / 2
        let halfH = (template?.defaultHeight ?? 92) / 2
        var x = Double(center.x) - halfW
        var y = Double(center.y) - halfH
        if boardStore.snapToGrid {
            let grid = boardStore.gridSize
            x = (x / grid).rounded() * grid
            y = (y / grid).rounded() * grid
        }
        return CGPoint(x: x, y: y)
    }

    // MARK: - Inline Text Editing

    private func beginInlineEdit(for node: DiagramNode, at screenLocation: CGPoint) {
        commitInlineEditIfNeeded()

        let worldClick = worldPoint(from: screenLocation)
        let subtitleWorldRect = BoardRenderer.nodeSubtitleRect(for: node)
        let isEditingSubtitle = worldClick.y <= subtitleWorldRect.maxY + 2
        let targetWorldRect = isEditingSubtitle ? subtitleWorldRect : BoardRenderer.nodeTitleRect(for: node)

        let screenOrigin = screenPoint(from: targetWorldRect.origin)
        let frame = CGRect(
            x: screenOrigin.x - 4,
            y: screenOrigin.y - 3,
            width: max(targetWorldRect.width * boardStore.zoom + 8, 120),
            height: max(targetWorldRect.height * boardStore.zoom + 6, 24)
        )

        let font: NSFont = isEditingSubtitle
            ? .systemFont(ofSize: max(11 * boardStore.zoom, 10), weight: .regular)
            : .systemFont(ofSize: max((node.shape == .text ? 16 : 14) * boardStore.zoom, 11), weight: node.shape == .text ? .bold : .semibold)

        presentInlineEditor(
            target: isEditingSubtitle ? .nodeSubtitle(node.id) : .nodeTitle(node.id),
            initialText: isEditingSubtitle ? node.subtitle : node.title,
            frame: frame,
            font: font,
            alignment: node.shape == .diamond ? .center : .left
        )
    }

    private func beginInlineEdit(for edge: DiagramEdge) {
        commitInlineEditIfNeeded()

        let routes = boardStore.routeCache.routes(for: boardStore.board)
        guard let route = routes[edge.id] else { return }

        let obstacleRects = boardStore.board.nodes.map(worldRect(for:))
        let worldCenter: CGPoint
        if let labelRect = BoardRenderer.connectorLabelRect(for: edge, route: route, obstacleRects: obstacleRects) {
            worldCenter = labelRect.center
        } else {
            worldCenter = route.midpoint
        }

        let screenCenter = screenPoint(from: worldCenter)
        let width = max(140 * boardStore.zoom, 130)
        let height = max(24 * boardStore.zoom, 24)
        let frame = CGRect(
            x: screenCenter.x - width / 2,
            y: screenCenter.y - height / 2,
            width: width,
            height: height
        )

        presentInlineEditor(
            target: .edgeLabel(edge.id),
            initialText: edge.label,
            frame: frame,
            font: .systemFont(ofSize: max(11 * boardStore.zoom, 11), weight: .medium),
            alignment: .center
        )
    }

    private func presentInlineEditor(
        target: InlineEditTarget,
        initialText: String,
        frame: CGRect,
        font: NSFont,
        alignment: NSTextAlignment
    ) {
        let field = NSTextField(frame: frame)
        field.stringValue = initialText
        field.font = font
        field.alignment = alignment
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.textColor = .labelColor
        field.lineBreakMode = .byClipping
        field.usesSingleLineMode = true
        field.wantsLayer = true
        field.layer?.cornerRadius = 5
        field.layer?.borderWidth = 1.5
        field.layer?.borderColor = NSColor.controlAccentColor.cgColor
        field.delegate = self

        addSubview(field)
        inlineEditorField = field
        inlineEditTarget = target
        isCancellingInlineEdit = false

        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    private func commitInlineEditIfNeeded() {
        guard let field = inlineEditorField, let target = inlineEditTarget else { return }
        inlineEditorField = nil
        inlineEditTarget = nil

        let shouldSave = !isCancellingInlineEdit
        isCancellingInlineEdit = false
        let text = field.stringValue
        field.removeFromSuperview()

        if shouldSave {
            switch target {
            case .nodeTitle(let nodeID):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    boardStore.updateNode(nodeID, title: trimmed)
                }
            case .nodeSubtitle(let nodeID):
                boardStore.updateNode(nodeID, subtitle: text.trimmingCharacters(in: .whitespacesAndNewlines))
            case .edgeLabel(let edgeID):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                boardStore.updateEdge(edgeID, label: trimmed, showsLabel: trimmed.isEmpty ? nil : true)
            }
        }

        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitInlineEditIfNeeded()
            window?.makeFirstResponder(self)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            isCancellingInlineEdit = true
            commitInlineEditIfNeeded()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitInlineEditIfNeeded()
    }

    // MARK: - Hover & Cursors

    private func updateHoverState(at screenPoint: CGPoint) {
        let previousNodeID = hoveredNodeID
        let previousPort = hoveredPort
        let previousResizeHandle = hoveredResizeHandle
        let previousWaypoint = hoveredWaypoint
        let previousMinimap = isHoveringMinimap

        isHoveringMinimap = minimapMetrics()?.panelRect.contains(screenPoint) ?? false

        if isHoveringMinimap || boardStore.activeTool == .pan || isSpacePanning {
            hoveredResizeHandle = nil
            hoveredPort = nil
            hoveredWaypoint = nil
            hoveredNodeID = nil
        } else if boardStore.activeTool == .select {
            hoveredResizeHandle = resizeHandle(at: screenPoint)?.handle
            if hoveredResizeHandle != nil {
                hoveredPort = nil
                hoveredWaypoint = nil
                hoveredNodeID = boardStore.selectedNode?.id
            } else if let portHit = connectionPort(at: screenPoint) {
                hoveredPort = portHit
                hoveredNodeID = portHit.nodeID
                hoveredWaypoint = nil
            } else {
                hoveredPort = nil
                hoveredWaypoint = manualWaypointHandle(at: screenPoint)
                hoveredNodeID = node(at: screenPoint)?.id ?? nearbyHoveredNodeID(at: screenPoint)
            }
        } else {
            hoveredResizeHandle = nil
            hoveredPort = nil
            hoveredWaypoint = nil
            hoveredNodeID = node(at: screenPoint)?.id
        }

        updateCursor()

        let portChanged = previousPort?.nodeID != hoveredPort?.nodeID || previousPort?.side != hoveredPort?.side
        let waypointChanged = previousWaypoint?.edgeID != hoveredWaypoint?.edgeID || previousWaypoint?.index != hoveredWaypoint?.index
        if previousNodeID != hoveredNodeID
            || portChanged
            || previousResizeHandle != hoveredResizeHandle
            || waypointChanged
            || previousMinimap != isHoveringMinimap {
            needsDisplay = true
        }
    }

    private func updateCursor() {
        if case .canvas = dragState {
            NSCursor.closedHand.set()
            return
        }
        if case .minimap = dragState {
            NSCursor.closedHand.set()
            return
        }
        if case .connectPort = dragState {
            NSCursor.crosshair.set()
            return
        }
        if isSpacePanning || boardStore.activeTool == .pan || isHoveringMinimap {
            NSCursor.openHand.set()
            return
        }
        if boardStore.activeTool == .connect || hoveredPort != nil {
            NSCursor.crosshair.set()
            return
        }
        if let handle = hoveredResizeHandle {
            cursor(for: handle).set()
            return
        }
        if hoveredWaypoint != nil {
            NSCursor.pointingHand.set()
            return
        }
        NSCursor.arrow.set()
    }

    private func cursor(for handle: ResizeHandle) -> NSCursor {
        switch handle {
        case .left, .right:
            .resizeLeftRight
        case .top, .bottom:
            .resizeUpDown
        case .topLeft, .bottomRight:
            DiagonalResizeCursors.nwse
        case .topRight, .bottomLeft:
            DiagonalResizeCursors.nesw
        }
    }

    private func handleArrowKey(_ event: NSEvent) -> Bool {
        guard boardStore.canCopySelection else { return false }
        guard !event.modifierFlags.contains(.command),
              !event.modifierFlags.contains(.control),
              !event.modifierFlags.contains(.option) else {
            return false
        }

        let fine = !event.modifierFlags.contains(.shift)

        switch event.keyCode {
        case 123:
            boardStore.nudgeSelection(.left, fine: fine)
        case 124:
            boardStore.nudgeSelection(.right, fine: fine)
        case 125:
            boardStore.nudgeSelection(.down, fine: fine)
        case 126:
            boardStore.nudgeSelection(.up, fine: fine)
        default:
            return false
        }

        return true
    }

    private func drawGrid(in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.saveGState()
        defer { context.restoreGState() }

        var spacing = BoardRenderer.gridSpacing * boardStore.zoom
        while spacing < 12 {
            spacing *= 2
        }

        let rawOffsetX = boardStore.viewportOffset.width.truncatingRemainder(dividingBy: spacing)
        let rawOffsetY = boardStore.viewportOffset.height.truncatingRemainder(dividingBy: spacing)
        let startX = rawOffsetX >= 0 ? rawOffsetX : rawOffsetX + spacing
        let startY = rawOffsetY >= 0 ? rawOffsetY : rawOffsetY + spacing

        let dotDiameter = min(max(2.1 * sqrt(boardStore.zoom), 1.5), 3.0)
        let radius = dotDiameter / 2

        context.setFillColor(NSColor.secondaryLabelColor.withAlphaComponent(0.28).cgColor)

        var x = startX
        while x <= rect.maxX + radius {
            var y = startY
            while y <= rect.maxY + radius {
                context.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: dotDiameter, height: dotDiameter))
                y += spacing
            }
            x += spacing
        }

        context.fillPath()
    }

    private func drawMarqueeSelection() {
        guard case .marquee(let origin, let current, _) = dragState else { return }

        let rect = normalizedRect(from: origin, to: current)
        guard rect.width > 2 || rect.height > 2 else { return }

        let path = NSBezierPath(rect: rect)
        NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        path.fill()

        NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func minimapMetrics() -> MinimapMetrics? {
        guard !boardStore.board.nodes.isEmpty, bounds.width >= 520, bounds.height >= 360 else { return nil }
        guard let worldBounds = minimapWorldBounds() else { return nil }

        let size = CGSize(width: min(184, bounds.width * 0.22), height: min(128, bounds.height * 0.22))
        let rect = CGRect(x: bounds.maxX - size.width - 16, y: bounds.minY + 16, width: size.width, height: size.height)
        let innerRect = rect.insetBy(dx: 10, dy: 10)
        let scale = min(innerRect.width / worldBounds.width, innerRect.height / worldBounds.height)
        guard scale.isFinite, scale > 0 else { return nil }

        let contentSize = CGSize(width: worldBounds.width * scale, height: worldBounds.height * scale)
        let contentOrigin = CGPoint(
            x: innerRect.midX - contentSize.width / 2,
            y: innerRect.midY - contentSize.height / 2
        )

        return MinimapMetrics(
            panelRect: rect,
            worldBounds: worldBounds,
            scale: scale,
            contentOrigin: contentOrigin
        )
    }

    private func drawMinimap() {
        guard let metrics = minimapMetrics() else { return }

        let backgroundPath = NSBezierPath(roundedRect: metrics.panelRect, xRadius: 8, yRadius: 8)
        NSColor.textBackgroundColor.withAlphaComponent(0.92).setFill()
        backgroundPath.fill()
        (isHoveringMinimap ? NSColor.controlAccentColor.withAlphaComponent(0.65) : NSColor.separatorColor.withAlphaComponent(0.45)).setStroke()
        backgroundPath.lineWidth = 1
        backgroundPath.stroke()

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }

        var centers: [DiagramNode.ID: CGPoint] = [:]
        for node in boardStore.board.nodes {
            centers[node.id] = metrics.mapPoint(worldRect(for: node).center)
            let nodeRect = metrics.mapRect(worldRect(for: node))
            let visibleRect = CGRect(
                x: nodeRect.minX,
                y: nodeRect.minY,
                width: max(nodeRect.width, 3),
                height: max(nodeRect.height, 3)
            )
            let path = NSBezierPath(roundedRect: visibleRect, xRadius: 2, yRadius: 2)
            nsColor(for: node.tint).withAlphaComponent(boardStore.selectedNodeIDs.contains(node.id) ? 0.95 : 0.58).setFill()
            path.fill()
        }

        context.setStrokeColor(NSColor.secondaryLabelColor.withAlphaComponent(0.36).cgColor)
        context.setLineWidth(1)
        for edge in boardStore.board.edges {
            guard let source = centers[edge.sourceNodeID], let target = centers[edge.targetNodeID] else { continue }
            context.move(to: source)
            context.addLine(to: target)
        }
        context.strokePath()

        let endpointIDs = boardStore.board.connectorEndpointNodeIDs
        for node in boardStore.board.nodes where endpointIDs.contains(node.id) {
            let nodeRect = metrics.mapRect(worldRect(for: node))
            let visibleRect = CGRect(
                x: nodeRect.minX,
                y: nodeRect.minY,
                width: max(nodeRect.width, 3),
                height: max(nodeRect.height, 3)
            )
            let path = NSBezierPath(roundedRect: visibleRect, xRadius: 2, yRadius: 2)
            nsColor(for: node.tint).withAlphaComponent(boardStore.selectedNodeIDs.contains(node.id) ? 0.95 : 0.58).setFill()
            path.fill()
        }

        let viewportPath = NSBezierPath(rect: metrics.mapRect(visibleWorldRect()))
        NSColor.controlAccentColor.withAlphaComponent(0.88).setStroke()
        viewportPath.lineWidth = 1.5
        viewportPath.stroke()
    }

    private func node(at screenPoint: CGPoint) -> DiagramNode? {
        let worldLocation = worldPoint(from: screenPoint)
        // Prefer visible foreground nodes before background container zones so nested components are easy to select.
        if let foreground = boardStore.board.nodes.reversed().first(where: { !$0.isHidden && !$0.shape.isBackgroundContainer && worldRect(for: $0).contains(worldLocation) }) {
            return foreground
        }
        return boardStore.board.nodes.reversed().first { node in
            !node.isHidden && node.shape.isBackgroundContainer && worldRect(for: node).contains(worldLocation)
        }
    }

    private func nearbyHoveredNodeID(at screenPoint: CGPoint) -> DiagramNode.ID? {
        guard let currentID = hoveredNodeID,
              let currentNode = boardStore.board.nodes.first(where: { $0.id == currentID }) else {
            return nil
        }
        let worldLocation = worldPoint(from: screenPoint)
        let pad = 24 / max(boardStore.zoom, 0.25)
        return worldRect(for: currentNode).insetBy(dx: -pad, dy: -pad).contains(worldLocation) ? currentID : nil
    }

    private func resizeHandle(at screenPoint: CGPoint) -> (node: DiagramNode, handle: ResizeHandle)? {
        guard let selectedNode = boardStore.selectedNode, !selectedNode.isLocked, !selectedNode.isHidden else { return nil }
        let worldLocation = worldPoint(from: screenPoint)
        let nodeRect = worldRect(for: selectedNode)

        for handle in ResizeHandle.allCases {
            let hitRect = BoardRenderer.worldResizeHandleHitRect(for: nodeRect, handle: handle, zoom: boardStore.zoom)
            if hitRect.contains(worldLocation) {
                return (selectedNode, handle)
            }
        }
        return nil
    }

    private func connectionPort(at screenPoint: CGPoint) -> (nodeID: DiagramNode.ID, side: ConnectorAnchorSide)? {
        var candidateIDs: [DiagramNode.ID] = []
        if let primary = boardStore.selectedNode?.id {
            candidateIDs.append(primary)
        }
        if let hovered = hoveredNodeID, !candidateIDs.contains(hovered) {
            candidateIDs.append(hovered)
        }
        guard !candidateIDs.isEmpty else { return nil }

        let worldLocation = worldPoint(from: screenPoint)
        let hitRadius = BoardRenderer.worldConnectionPortHitRadius(zoom: boardStore.zoom)

        for nodeID in candidateIDs {
            guard let node = boardStore.board.nodes.first(where: { $0.id == nodeID }) else { continue }
            let rect = worldRect(for: node)
            for side in ConnectorAnchorSide.allCases {
                let center = BoardRenderer.worldConnectionPortCenter(for: rect, side: side, zoom: boardStore.zoom)
                if hypot(worldLocation.x - center.x, worldLocation.y - center.y) <= hitRadius {
                    return (node.id, side)
                }
            }
        }
        return nil
    }

    private func connectionTarget(at screenPoint: CGPoint, excluding sourceNodeID: DiagramNode.ID) -> (nodeID: DiagramNode.ID, side: ConnectorAnchorSide)? {
        let worldLocation = worldPoint(from: screenPoint)
        let pad = 22 / max(boardStore.zoom, 0.25)

        for node in boardStore.board.nodes.reversed() where node.id != sourceNodeID && !node.isHidden {
            let rect = worldRect(for: node)
            if rect.insetBy(dx: -pad, dy: -pad).contains(worldLocation) {
                let nearestSide = ConnectorAnchorSide.allCases.min { lhs, rhs in
                    let leftAnchor = lhs.anchorPoint(in: rect)
                    let rightAnchor = rhs.anchorPoint(in: rect)
                    return hypot(worldLocation.x - leftAnchor.x, worldLocation.y - leftAnchor.y)
                        < hypot(worldLocation.x - rightAnchor.x, worldLocation.y - rightAnchor.y)
                } ?? .left
                return (node.id, nearestSide)
            }
        }
        return nil
    }

    private func edge(at screenPoint: CGPoint) -> DiagramEdge? {
        let worldLocation = worldPoint(from: screenPoint)
        let hitTolerance = max(8 / max(boardStore.zoom, 0.25), 6)
        let routes = boardStore.routeCache.routes(for: boardStore.board)

        return boardStore.board.edges.reversed().first { edge in
            guard let connectorPath = routes[edge.id] else { return false }
            return connectorPath.segments.contains { segment in
                distance(from: worldLocation, toSegmentStart: segment.start, end: segment.end) <= hitTolerance
            }
        }
    }

    private func nodeIDs(in screenRect: CGRect) -> Set<DiagramNode.ID> {
        Set(boardStore.board.nodes.compactMap { node in
            !node.isHidden && screenRect.intersects(self.screenRect(for: node)) ? node.id : nil
        })
    }

    private func minimapWorldBounds() -> CGRect? {
        let nodeRects = boardStore.board.nodes.map(worldRect(for:))
        guard var bounds = nodeRects.first else { return nil }

        for rect in nodeRects.dropFirst() {
            bounds = bounds.union(rect)
        }

        bounds = bounds.union(visibleWorldRect())
        return bounds.insetBy(dx: -80, dy: -80)
    }

    private func visibleWorldRect() -> CGRect {
        CGRect(
            x: (bounds.minX - boardStore.viewportOffset.width) / boardStore.zoom,
            y: (bounds.minY - boardStore.viewportOffset.height) / boardStore.zoom,
            width: bounds.width / boardStore.zoom,
            height: bounds.height / boardStore.zoom
        )
    }

    private func worldRect(for node: DiagramNode) -> CGRect {
        CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
    }

    private func screenRect(for node: DiagramNode) -> CGRect {
        CGRect(
            x: node.x * Double(boardStore.zoom) + Double(boardStore.viewportOffset.width),
            y: node.y * Double(boardStore.zoom) + Double(boardStore.viewportOffset.height),
            width: node.width * Double(boardStore.zoom),
            height: node.height * Double(boardStore.zoom)
        )
    }

    private func distance(from point: CGPoint, toSegmentStart start: CGPoint, end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y

        guard dx != 0 || dy != 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }

        let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / (dx * dx + dy * dy)))
        let projection = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
        return hypot(point.x - projection.x, point.y - projection.y)
    }

    private func normalizedRect(from firstPoint: CGPoint, to secondPoint: CGPoint) -> CGRect {
        CGRect(
            x: min(firstPoint.x, secondPoint.x),
            y: min(firstPoint.y, secondPoint.y),
            width: abs(secondPoint.x - firstPoint.x),
            height: abs(secondPoint.y - firstPoint.y)
        )
    }

    private func nsColor(for tint: NodeTint) -> NSColor {
        BoardRenderer.nsColor(for: tint)
    }

    private func worldPoint(from screenPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: (screenPoint.x - boardStore.viewportOffset.width) / boardStore.zoom,
            y: (screenPoint.y - boardStore.viewportOffset.height) / boardStore.zoom
        )
    }

    private func screenPoint(from worldPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: worldPoint.x * boardStore.zoom + boardStore.viewportOffset.width,
            y: worldPoint.y * boardStore.zoom + boardStore.viewportOffset.height
        )
    }

    private func manualWaypointHandle(at screenPoint: CGPoint) -> (edgeID: DiagramEdge.ID, index: Int)? {
        guard let edge = boardStore.selectedEdge,
              edge.style == .orthogonal,
              let manualRoute = edge.manualRoute else {
            return nil
        }

        let hitDistance = max(10 * boardStore.zoom, 8)
        for (index, waypoint) in manualRoute.waypoints.enumerated() where hypot(
            screenPoint.x - self.screenPoint(from: waypoint.point).x,
            screenPoint.y - self.screenPoint(from: waypoint.point).y
        ) <= hitDistance {
            return (edge.id, index)
        }

        return nil
    }

    private func manualWaypointIndexAtContextPoint(for edge: DiagramEdge) -> Int? {
        guard let contextCanvasPoint,
              let manualRoute = edge.manualRoute else {
            return nil
        }

        let hitDistance = max(12 * boardStore.zoom, 10)
        return manualRoute.waypoints.indices.min { first, second in
            let firstPoint = screenPoint(from: manualRoute.waypoints[first].point)
            let secondPoint = screenPoint(from: manualRoute.waypoints[second].point)
            return hypot(contextCanvasPoint.x - firstPoint.x, contextCanvasPoint.y - firstPoint.y)
                < hypot(contextCanvasPoint.x - secondPoint.x, contextCanvasPoint.y - secondPoint.y)
        }.flatMap { index in
            let point = screenPoint(from: manualRoute.waypoints[index].point)
            return hypot(contextCanvasPoint.x - point.x, contextCanvasPoint.y - point.y) <= hitDistance ? index : nil
        }
    }

    private func anchorSide(for point: CGPoint, in rect: CGRect) -> ConnectorAnchorSide {
        let distances: [(ConnectorAnchorSide, CGFloat)] = [
            (.left, abs(point.x - rect.minX)),
            (.right, abs(point.x - rect.maxX)),
            (.top, abs(point.y - rect.maxY)),
            (.bottom, abs(point.y - rect.minY))
        ]
        return distances.min { $0.1 < $1.1 }?.0 ?? .right
    }

    private func componentMenu(for node: DiagramNode) -> NSMenu {
        let menu = NSMenu()

        if boardStore.selectedGroup != nil {
            menu.addItem(actionItem("Rename Group...", action: #selector(renameGroupFromMenu), imageName: "pencil"))
        } else if !boardStore.hasMultipleSelectedNodes {
            menu.addItem(actionItem("Rename...", action: #selector(renameComponentFromMenu), imageName: "pencil"))
            menu.addItem(actionItem("Edit Notes...", action: #selector(editNotesFromMenu), imageName: "note.text"))
        }

        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        if boardStore.canConnectSelectedNodes {
            menu.addItem(actionItem("Connect Selection", action: #selector(connectSelectionFromMenu), imageName: "point.3.connected.trianglepath.dotted"))
        }
        menu.addItem(actionItem("Start Connector", action: #selector(startConnectorFromMenu), imageName: "arrow.right"))

        menu.addItem(.separator())
        menu.addItem(actionItem(boardStore.hasMultipleSelectedNodes ? "Duplicate Selection" : "Duplicate", action: #selector(duplicateFromMenu), imageName: "plus.square.on.square"))
        menu.addItem(actionItem(boardStore.hasMultipleSelectedNodes ? "Copy Selection" : "Copy", action: #selector(copyFromMenu), imageName: "doc.on.doc", enabled: boardStore.canCopySelection))
        menu.addItem(actionItem("Copy as PNG", action: #selector(copyAsPNGFromMenu), imageName: "photo", enabled: boardStore.canCopySelection))
        menu.addItem(actionItem("Copy as SVG", action: #selector(copyAsSVGFromMenu), imageName: "chevron.left.forwardslash.chevron.right", enabled: boardStore.canCopySelection))
        menu.addItem(actionItem(boardStore.hasMultipleSelectedNodes ? "Cut Selection" : "Cut", action: #selector(cutFromMenu), imageName: "scissors", enabled: boardStore.canCopySelection))
        menu.addItem(actionItem("Paste", action: #selector(pasteFromMenu), imageName: "doc.on.clipboard", enabled: boardStore.canPasteSelection))

        if boardStore.hasMultipleSelectedNodes {
            addArrangeItems(to: menu)
            menu.addItem(.separator())
        }

        addLayerItems(to: menu)
        menu.addItem(.separator())

        addColorItems(to: menu)
        addShapeItems(to: menu, node: node)
        addSymbolItems(to: menu, node: node)
        menu.addItem(.separator())
        menu.addItem(actionItem(node.isLocked ? "Unlock" : "Lock", action: #selector(toggleLockFromMenu), imageName: node.isLocked ? "lock.open" : "lock"))
        menu.addItem(actionItem("Hide", action: #selector(hideFromMenu), imageName: "eye.slash"))
        menu.addItem(.separator())

        if boardStore.canUngroupSelection {
            menu.addItem(actionItem("Ungroup", action: #selector(ungroupFromMenu), imageName: "rectangle.3.group.bubble.left"))
        } else if boardStore.canGroupSelectedNodes {
            menu.addItem(actionItem("Group Selection", action: #selector(groupSelectionFromMenu), imageName: "rectangle.3.group"))
        }

        menu.addItem(actionItem(boardStore.hasMultipleSelectedNodes ? "Delete Selection" : "Delete", action: #selector(deleteFromMenu), imageName: "trash", destructive: true))

        return menu
    }

    private func connectorMenu() -> NSMenu {
        let menu = NSMenu()
        let edge = contextEdgeID.flatMap { id in
            boardStore.board.edges.first { $0.id == id }
        }
        menu.addItem(actionItem("Rename Label...", action: #selector(renameConnectorFromMenu), imageName: "tag"))
        menu.addItem(actionItem(
            edge?.showsLabel == false ? "Show Label" : "Hide Label",
            action: #selector(toggleConnectorLabelFromMenu),
            imageName: edge?.showsLabel == false ? "text.badge.plus" : "text.badge.minus"
        ))
        menu.addItem(actionItem("Toggle Arrow", action: #selector(toggleArrowFromMenu), imageName: "arrow.right"))
        menu.addItem(actionItem("Reverse Direction", action: #selector(reverseConnectorFromMenu), imageName: "arrow.left.arrow.right"))
        addConnectorStyleItems(to: menu, edge: edge)
        if edge?.style == .orthogonal {
            menu.addItem(.separator())
            menu.addItem(actionItem("Add Bend Here", action: #selector(addManualBendFromMenu), imageName: "plus"))
            if let edge, manualWaypointIndexAtContextPoint(for: edge) != nil {
                menu.addItem(actionItem("Remove Bend", action: #selector(removeManualBendFromMenu), imageName: "minus"))
            }
            if edge?.manualRoute != nil {
                menu.addItem(actionItem("Reset to Automatic Route", action: #selector(resetManualRouteFromMenu), imageName: "arrow.triangle.2.circlepath"))
            }
        }
        addConnectorKindItems(to: menu, edge: edge)
        menu.addItem(.separator())
        menu.addItem(actionItem("Delete Connector", action: #selector(deleteFromMenu), imageName: "trash", destructive: true))
        return menu
    }

    private func canvasMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(actionItem("Add Component Here", action: #selector(addComponentHereFromMenu), imageName: "plus.square.on.square"))
        menu.addItem(actionItem("Paste", action: #selector(pasteFromMenu), imageName: "doc.on.clipboard", enabled: boardStore.canPasteSelection))

        if boardStore.hasSelection {
            menu.addItem(.separator())
            menu.addItem(actionItem("Copy Selection", action: #selector(copyFromMenu), imageName: "doc.on.doc", enabled: boardStore.canCopySelection))
            menu.addItem(actionItem("Cut Selection", action: #selector(cutFromMenu), imageName: "scissors", enabled: boardStore.canCopySelection))
            menu.addItem(actionItem("Delete Selection", action: #selector(deleteFromMenu), imageName: "trash", destructive: true))
        }

        menu.addItem(.separator())
        menu.addItem(actionItem("Copy Board as PNG", action: #selector(copyBoardAsPNGFromMenu), imageName: "photo", enabled: !boardStore.board.nodes.isEmpty))
        menu.addItem(actionItem("Copy Board as SVG", action: #selector(copyBoardAsSVGFromMenu), imageName: "chevron.left.forwardslash.chevron.right", enabled: !boardStore.board.nodes.isEmpty))
        menu.addItem(.separator())
        menu.addItem(actionItem(
            boardStore.board.backgroundStyle == .grid ? "Use Solid Background" : "Use Grid Background",
            action: #selector(toggleBackgroundFromMenu),
            imageName: boardStore.board.backgroundStyle == .grid ? "square" : "square.grid.3x3"
        ))
        menu.addItem(actionItem("Zoom to Fit", action: #selector(zoomToFitFromMenu), imageName: "arrow.up.left.and.down.right.magnifyingglass", enabled: !boardStore.board.nodes.isEmpty))
        menu.addItem(actionItem("Reset View", action: #selector(resetViewFromMenu), imageName: "1.magnifyingglass"))
        return menu
    }

    private func addArrangeItems(to menu: NSMenu) {
        let alignMenu = NSMenu()
        alignMenu.addItem(actionItem("Left", action: #selector(alignLeftFromMenu), imageName: "align.horizontal.left", enabled: boardStore.canAlignSelectedNodes))
        alignMenu.addItem(actionItem("Center", action: #selector(alignCenterFromMenu), imageName: "align.horizontal.center", enabled: boardStore.canAlignSelectedNodes))
        alignMenu.addItem(actionItem("Right", action: #selector(alignRightFromMenu), imageName: "align.horizontal.right", enabled: boardStore.canAlignSelectedNodes))
        alignMenu.addItem(.separator())
        alignMenu.addItem(actionItem("Top", action: #selector(alignTopFromMenu), imageName: "align.vertical.top", enabled: boardStore.canAlignSelectedNodes))
        alignMenu.addItem(actionItem("Middle", action: #selector(alignMiddleFromMenu), imageName: "align.vertical.center", enabled: boardStore.canAlignSelectedNodes))
        alignMenu.addItem(actionItem("Bottom", action: #selector(alignBottomFromMenu), imageName: "align.vertical.bottom", enabled: boardStore.canAlignSelectedNodes))

        let alignItem = NSMenuItem(title: "Align", action: nil, keyEquivalent: "")
        alignItem.image = SymbolCatalog.image(named: "rectangle.alignleft")
        menu.addItem(alignItem)
        menu.setSubmenu(alignMenu, for: alignItem)

        let distributeMenu = NSMenu()
        distributeMenu.addItem(actionItem("Horizontally", action: #selector(distributeHorizontallyFromMenu), imageName: "arrow.left.and.right", enabled: boardStore.canDistributeSelectedNodes))
        distributeMenu.addItem(actionItem("Vertically", action: #selector(distributeVerticallyFromMenu), imageName: "arrow.up.and.down", enabled: boardStore.canDistributeSelectedNodes))

        let distributeItem = NSMenuItem(title: "Distribute", action: nil, keyEquivalent: "")
        distributeItem.image = SymbolCatalog.image(named: "square.grid.3x1.below.line.grid.1x2")
        menu.addItem(distributeItem)
        menu.setSubmenu(distributeMenu, for: distributeItem)
    }

    private func addLayerItems(to menu: NSMenu) {
        let layerMenu = NSMenu()
        layerMenu.addItem(actionItem("Bring Forward", action: #selector(bringForwardFromMenu), imageName: "square.2.layers.3d.top.filled", enabled: boardStore.canReorderSelection))
        layerMenu.addItem(actionItem("Send Backward", action: #selector(sendBackwardFromMenu), imageName: "square.2.layers.3d.bottom.filled", enabled: boardStore.canReorderSelection))
        layerMenu.addItem(.separator())
        layerMenu.addItem(actionItem("Bring to Front", action: #selector(bringToFrontFromMenu), imageName: "rectangle.on.rectangle", enabled: boardStore.canReorderSelection))
        layerMenu.addItem(actionItem("Send to Back", action: #selector(sendToBackFromMenu), imageName: "rectangle.on.rectangle.slash", enabled: boardStore.canReorderSelection))

        let layerItem = NSMenuItem(title: "Layer", action: nil, keyEquivalent: "")
        layerItem.image = SymbolCatalog.image(named: "square.3.layers.3d")
        menu.addItem(layerItem)
        menu.setSubmenu(layerMenu, for: layerItem)
    }

    private func addColorItems(to menu: NSMenu) {
        let colorMenu = NSMenu()
        for tint in NodeTint.allCases {
            let item = actionItem(tint.rawValue.capitalized, action: #selector(setTintFromMenu), imageName: "circle.fill")
            item.representedObject = tint.rawValue
            colorMenu.addItem(item)
        }

        let colorItem = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        colorItem.image = SymbolCatalog.image(named: "paintpalette")
        menu.addItem(colorItem)
        menu.setSubmenu(colorMenu, for: colorItem)
    }

    private func addShapeItems(to menu: NSMenu, node: DiagramNode) {
        let shapeMenu = NSMenu()
        for shape in NodeShape.allCases {
            let item = actionItem(shape.title, action: #selector(setShapeFromMenu), imageName: shape.symbolName)
            item.representedObject = shape.rawValue
            item.state = node.shape == shape ? .on : .off
            shapeMenu.addItem(item)
        }

        let shapeItem = NSMenuItem(title: "Shape", action: nil, keyEquivalent: "")
        shapeItem.image = SymbolCatalog.image(named: node.shape.symbolName)
        menu.addItem(shapeItem)
        menu.setSubmenu(shapeMenu, for: shapeItem)
    }

    private func addConnectorStyleItems(to menu: NSMenu, edge: DiagramEdge?) {
        let styleMenu = NSMenu()
        for style in ConnectorStyle.allCases {
            let item = actionItem(style.title, action: #selector(setConnectorStyleFromMenu), imageName: style.symbolName)
            item.representedObject = style.rawValue
            item.state = edge?.style == style ? .on : .off
            styleMenu.addItem(item)
        }

        let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        styleItem.image = SymbolCatalog.image(named: edge?.style.symbolName ?? ConnectorStyle.orthogonal.symbolName)
        menu.addItem(styleItem)
        menu.setSubmenu(styleMenu, for: styleItem)
    }

    private func addSymbolItems(to menu: NSMenu, node: DiagramNode) {
        let symbolMenu = NSMenu()
        let templates = ComponentTemplate.library.filter { $0.category == node.category }.prefix(8)
        for template in templates {
            let item = actionItem(template.title, action: #selector(setSymbolFromMenu), imageName: template.symbolName)
            item.representedObject = template.symbolName
            symbolMenu.addItem(item)
        }

        if !symbolMenu.items.isEmpty {
            symbolMenu.addItem(.separator())
        }
        symbolMenu.addItem(actionItem("Custom Symbol...", action: #selector(customSymbolFromMenu), imageName: "square.text.square"))

        let symbolItem = NSMenuItem(title: "Symbol", action: nil, keyEquivalent: "")
        symbolItem.image = SymbolCatalog.image(named: "sparkles.rectangle.stack")
        menu.addItem(symbolItem)
        menu.setSubmenu(symbolMenu, for: symbolItem)
    }

    private func addConnectorKindItems(to menu: NSMenu, edge: DiagramEdge?) {
        let kindMenu = NSMenu()
        for kind in ConnectorKind.allCases {
            let item = actionItem(kind.title, action: #selector(setConnectorKindFromMenu), imageName: kind.symbolName)
            item.representedObject = kind.rawValue
            item.state = edge?.kind == kind ? .on : .off
            kindMenu.addItem(item)
        }

        let kindItem = NSMenuItem(title: "Type", action: nil, keyEquivalent: "")
        kindItem.image = SymbolCatalog.image(named: edge?.kind.symbolName ?? ConnectorKind.generic.symbolName)
        menu.addItem(kindItem)
        menu.setSubmenu(kindMenu, for: kindItem)
    }

    private func actionItem(_ title: String, action: Selector, imageName: String, enabled: Bool = true, destructive: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        item.image = SymbolCatalog.image(named: imageName)
        if destructive {
            item.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.systemRed])
        }
        return item
    }

    @objc private func renameComponentFromMenu() {
        guard let contextNodeID,
              let node = boardStore.board.nodes.first(where: { $0.id == contextNodeID }),
              let name = prompt(title: "Rename Component", message: "Enter a new component title.", value: node.title) else {
            return
        }
        boardStore.updateNode(contextNodeID, title: name)
        needsDisplay = true
    }

    @objc private func editNotesFromMenu() {
        guard let contextNodeID,
              let node = boardStore.board.nodes.first(where: { $0.id == contextNodeID }),
              let notes = promptMultiline(title: "Edit Notes", message: node.title, value: node.notes) else {
            return
        }
        boardStore.updateNode(contextNodeID, notes: notes)
        needsDisplay = true
    }

    @objc private func renameGroupFromMenu() {
        guard let group = boardStore.selectedGroup,
              let name = prompt(title: "Rename Group", message: "Enter a new group name.", value: group.name) else {
            return
        }
        boardStore.updateGroup(group.id, name: name)
        needsDisplay = true
    }

    @objc private func renameConnectorFromMenu() {
        guard let contextEdgeID,
              let edge = boardStore.board.edges.first(where: { $0.id == contextEdgeID }),
              let label = prompt(title: "Rename Connector", message: "Enter a connector label.", value: edge.label) else {
            return
        }
        boardStore.updateEdge(contextEdgeID, label: label)
        needsDisplay = true
    }

    @objc private func customSymbolFromMenu() {
        let currentSymbol = contextNodeID.flatMap { id in
            boardStore.board.nodes.first { $0.id == id }?.symbolName
        } ?? "square.stack.3d.up"

        guard let symbolName = prompt(title: "Change Symbol", message: "Enter an SF Symbol name.", value: currentSymbol) else {
            return
        }
        updateContextNodes(symbolName: symbolName)
        needsDisplay = true
    }

    @objc private func duplicateFromMenu() {
        if let contextNodeID {
            boardStore.duplicateNode(contextNodeID)
        } else {
            boardStore.duplicateSelection()
        }
        needsDisplay = true
    }

    @objc private func connectSelectionFromMenu() {
        boardStore.connectSelectedNodes()
        needsDisplay = true
    }

    @objc private func startConnectorFromMenu() {
        guard let contextNodeID else { return }
        boardStore.startConnection(from: contextNodeID)
        needsDisplay = true
    }

    @objc private func copyFromMenu() {
        boardStore.copySelection()
        needsDisplay = true
    }

    @objc private func copyAsPNGFromMenu() {
        boardStore.copyAsPNG(selectionOnly: !boardStore.selectedNodeIDs.isEmpty)
    }

    @objc private func copyAsSVGFromMenu() {
        boardStore.copyAsSVG(selectionOnly: !boardStore.selectedNodeIDs.isEmpty)
    }

    @objc private func copyBoardAsPNGFromMenu() {
        boardStore.copyAsPNG(selectionOnly: false)
    }

    @objc private func copyBoardAsSVGFromMenu() {
        boardStore.copyAsSVG(selectionOnly: false)
    }

    @objc private func zoomToFitFromMenu() {
        boardStore.zoomToFit(viewportSize: bounds.size)
        needsDisplay = true
    }

    @objc private func cutFromMenu() {
        boardStore.cutSelection()
        needsDisplay = true
    }

    @objc private func pasteFromMenu() {
        let point = contextCanvasPoint.map(worldPoint(from:))
        boardStore.pasteSelection(atWorldPoint: point)
        needsDisplay = true
    }

    @objc private func deleteFromMenu() {
        boardStore.deleteSelection()
        needsDisplay = true
    }

    @objc private func addComponentHereFromMenu() {
        let point = worldPoint(from: contextCanvasPoint ?? CGPoint(x: bounds.midX, y: bounds.midY))
        boardStore.addNode(from: .defaultTemplate, atWorldPoint: point)
        needsDisplay = true
    }

    @objc private func resetViewFromMenu() {
        boardStore.resetViewport()
        needsDisplay = true
    }

    @objc private func toggleBackgroundFromMenu() {
        boardStore.toggleBackgroundStyle()
        needsDisplay = true
    }

    @objc private func toggleLockFromMenu() {
        if boardStore.hasMultipleSelectedNodes {
            let shouldLock = boardStore.selectedNodes.contains { !$0.isLocked }
            boardStore.setLocked(shouldLock, for: boardStore.selectedNodeIDs)
        } else if let contextNodeID {
            boardStore.toggleLock(for: contextNodeID)
        }
        needsDisplay = true
    }

    @objc private func hideFromMenu() {
        if boardStore.hasMultipleSelectedNodes {
            boardStore.setHidden(true, for: boardStore.selectedNodeIDs)
        } else if let contextNodeID {
            boardStore.setHidden(true, for: [contextNodeID])
        }
        needsDisplay = true
    }

    @objc private func setShapeFromMenu(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let shape = NodeShape(rawValue: rawValue) else {
            return
        }
        if boardStore.hasMultipleSelectedNodes || boardStore.selectedGroup != nil {
            boardStore.updateSelectedNodes(shape: shape)
        } else if let contextNodeID {
            boardStore.updateNode(contextNodeID, shape: shape)
        }
        needsDisplay = true
    }

    @objc private func setConnectorStyleFromMenu(_ sender: NSMenuItem) {
        guard let contextEdgeID,
              let rawValue = sender.representedObject as? String,
              let style = ConnectorStyle(rawValue: rawValue) else {
            return
        }
        boardStore.updateEdge(contextEdgeID, style: style)
        needsDisplay = true
    }

    @objc private func reverseConnectorFromMenu() {
        guard let contextEdgeID else { return }
        boardStore.reverseEdge(contextEdgeID)
        needsDisplay = true
    }

    @objc private func setTintFromMenu(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let tint = NodeTint(rawValue: rawValue) else {
            return
        }
        updateContextNodes(tint: tint)
        needsDisplay = true
    }

    @objc private func setSymbolFromMenu(_ sender: NSMenuItem) {
        guard let symbolName = sender.representedObject as? String else { return }
        updateContextNodes(symbolName: symbolName)
        needsDisplay = true
    }

    @objc private func setConnectorKindFromMenu(_ sender: NSMenuItem) {
        guard let contextEdgeID,
              let rawValue = sender.representedObject as? String,
              let kind = ConnectorKind(rawValue: rawValue) else {
            return
        }
        boardStore.updateEdge(contextEdgeID, kind: kind)
        needsDisplay = true
    }

    @objc private func toggleArrowFromMenu() {
        guard let contextEdgeID,
              let edge = boardStore.board.edges.first(where: { $0.id == contextEdgeID }) else {
            return
        }
        boardStore.updateEdge(contextEdgeID, hasArrow: !edge.hasArrow)
        needsDisplay = true
    }

    @objc private func toggleConnectorLabelFromMenu() {
        guard let contextEdgeID,
              let edge = boardStore.board.edges.first(where: { $0.id == contextEdgeID }) else {
            return
        }
        boardStore.updateEdge(contextEdgeID, showsLabel: !edge.showsLabel)
        needsDisplay = true
    }

    @objc private func toggleConnectorStyleFromMenu() {
        guard let contextEdgeID,
              let edge = boardStore.board.edges.first(where: { $0.id == contextEdgeID }) else {
            return
        }

        boardStore.updateEdge(contextEdgeID, style: edge.style == .orthogonal ? .straight : .orthogonal)
        needsDisplay = true
    }

    @objc private func addManualBendFromMenu() {
        guard let edgeID = contextEdgeID,
              let edge = boardStore.board.edges.first(where: { $0.id == edgeID }),
              edge.style == .orthogonal,
              let location = contextCanvasPoint,
              let route = boardStore.routeCache.route(for: edgeID, in: boardStore.board),
              let source = boardStore.board.nodes.first(where: { $0.id == edge.sourceNodeID }),
              let target = boardStore.board.nodes.first(where: { $0.id == edge.targetNodeID }) else {
            return
        }

        let sourceSide = edge.manualRoute?.sourceSide ?? anchorSide(for: route.start, in: worldRect(for: source))
        let targetSide = edge.manualRoute?.targetSide ?? anchorSide(for: route.end, in: worldRect(for: target))
        var manualRoute = edge.manualRoute ?? ManualConnectorRoute(
            sourceSide: sourceSide,
            targetSide: targetSide,
            waypoints: []
        )
        manualRoute.waypoints.append(DiagramPoint(worldPoint(from: location)))
        boardStore.setManualRoute(manualRoute, for: edgeID)
        needsDisplay = true
    }

    @objc private func removeManualBendFromMenu() {
        guard let edgeID = contextEdgeID,
              let edge = boardStore.board.edges.first(where: { $0.id == edgeID }),
              let index = manualWaypointIndexAtContextPoint(for: edge) else {
            return
        }
        boardStore.removeManualWaypoint(for: edgeID, at: index)
        needsDisplay = true
    }

    @objc private func resetManualRouteFromMenu() {
        guard let edgeID = contextEdgeID else { return }
        boardStore.setManualRoute(nil, for: edgeID)
        needsDisplay = true
    }

    @objc private func groupSelectionFromMenu() {
        boardStore.groupSelectedNodes()
        needsDisplay = true
    }

    @objc private func ungroupFromMenu() {
        boardStore.ungroupSelection()
        needsDisplay = true
    }

    @objc private func alignLeftFromMenu() {
        boardStore.alignSelectedNodes(.left)
        needsDisplay = true
    }

    @objc private func alignCenterFromMenu() {
        boardStore.alignSelectedNodes(.horizontalCenter)
        needsDisplay = true
    }

    @objc private func alignRightFromMenu() {
        boardStore.alignSelectedNodes(.right)
        needsDisplay = true
    }

    @objc private func alignTopFromMenu() {
        boardStore.alignSelectedNodes(.top)
        needsDisplay = true
    }

    @objc private func alignMiddleFromMenu() {
        boardStore.alignSelectedNodes(.verticalMiddle)
        needsDisplay = true
    }

    @objc private func alignBottomFromMenu() {
        boardStore.alignSelectedNodes(.bottom)
        needsDisplay = true
    }

    @objc private func distributeHorizontallyFromMenu() {
        boardStore.distributeSelectedNodes(.horizontal)
        needsDisplay = true
    }

    @objc private func distributeVerticallyFromMenu() {
        boardStore.distributeSelectedNodes(.vertical)
        needsDisplay = true
    }

    @objc private func bringForwardFromMenu() {
        boardStore.bringSelectionForward()
        needsDisplay = true
    }

    @objc private func sendBackwardFromMenu() {
        boardStore.sendSelectionBackward()
        needsDisplay = true
    }

    @objc private func bringToFrontFromMenu() {
        boardStore.bringSelectionToFront()
        needsDisplay = true
    }

    @objc private func sendToBackFromMenu() {
        boardStore.sendSelectionToBack()
        needsDisplay = true
    }

    private func prompt(title: String, message: String, value: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let textField = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 24))
        textField.stringValue = value
        alert.accessoryView = textField

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let trimmedValue = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedValue.isEmpty ? nil : trimmedValue
    }

    private func promptMultiline(title: String, message: String, value: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 360, height: 160))
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let textView = NSTextView(frame: scrollView.bounds)
        textView.autoresizingMask = [.width]
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.string = value
        textView.isRichText = false
        textView.textContainerInset = CGSize(width: 6, height: 6)

        scrollView.documentView = textView
        alert.accessoryView = scrollView

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func updateContextNodes(tint: NodeTint? = nil, symbolName: String? = nil) {
        if boardStore.hasMultipleSelectedNodes || boardStore.selectedGroup != nil {
            boardStore.updateSelectedNodes(tint: tint, symbolName: symbolName)
        } else if let contextNodeID {
            boardStore.updateNode(contextNodeID, symbolName: symbolName, tint: tint)
        } else {
            boardStore.updateSelectedNodes(tint: tint, symbolName: symbolName)
        }
    }
}

private enum InlineEditTarget {
    case nodeTitle(DiagramNode.ID)
    case nodeSubtitle(DiagramNode.ID)
    case edgeLabel(DiagramEdge.ID)
}

private struct MinimapMetrics {
    var panelRect: CGRect
    var worldBounds: CGRect
    var scale: CGFloat
    var contentOrigin: CGPoint

    func mapPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: contentOrigin.x + (point.x - worldBounds.minX) * scale,
            y: contentOrigin.y + (point.y - worldBounds.minY) * scale
        )
    }

    func mapRect(_ worldRect: CGRect) -> CGRect {
        let origin = mapPoint(worldRect.origin)
        return CGRect(x: origin.x, y: origin.y, width: worldRect.width * scale, height: worldRect.height * scale)
    }

    func worldPoint(for screenPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: worldBounds.minX + (screenPoint.x - contentOrigin.x) / scale,
            y: worldBounds.minY + (screenPoint.y - contentOrigin.y) / scale
        )
    }
}

private enum DragState {
    case minimap
    case node(id: DiagramNode.ID, startPoint: CGPoint, movingIDs: Set<DiagramNode.ID>, originalPositions: [DiagramNode.ID: CGPoint], hasRegisteredUndo: Bool)
    case resize(id: DiagramNode.ID, handle: ResizeHandle, startPoint: CGPoint, originalRect: CGRect, hasRegisteredUndo: Bool)
    case connectPort(sourceNodeID: DiagramNode.ID, sourceSide: ConnectorAnchorSide, currentWorldPoint: CGPoint, targetNodeID: DiagramNode.ID?, targetSide: ConnectorAnchorSide?)
    case connectorWaypoint(edgeID: DiagramEdge.ID, index: Int, hasRegisteredUndo: Bool)
    case canvas(lastPoint: CGPoint)
    case marquee(origin: CGPoint, current: CGPoint, initialSelection: Set<DiagramNode.ID>)
}

@MainActor
private enum DiagonalResizeCursors {
    static let nwse = makeDiagonalCursor(nwToSe: true)
    static let nesw = makeDiagonalCursor(nwToSe: false)

    private static func makeDiagonalCursor(nwToSe: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: nwToSe ? -.pi / 4 : .pi / 4)

            let shaft = NSBezierPath()
            shaft.move(to: CGPoint(x: -6, y: 0))
            shaft.line(to: CGPoint(x: 6, y: 0))
            shaft.move(to: CGPoint(x: -3.5, y: 2.5))
            shaft.line(to: CGPoint(x: -6.5, y: 0))
            shaft.line(to: CGPoint(x: -3.5, y: -2.5))
            shaft.move(to: CGPoint(x: 3.5, y: 2.5))
            shaft.line(to: CGPoint(x: 6.5, y: 0))
            shaft.line(to: CGPoint(x: 3.5, y: -2.5))

            NSColor.white.setStroke()
            shaft.lineWidth = 3.2
            shaft.lineCapStyle = .round
            shaft.lineJoinStyle = .round
            shaft.stroke()

            NSColor.black.setStroke()
            shaft.lineWidth = 1.4
            shaft.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }
}

private extension CGRect {
    var center: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}
