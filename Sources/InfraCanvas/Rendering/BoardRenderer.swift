import AppKit
import CoreGraphics
import Foundation

struct ConnectorRouteGeometryKey: Equatable {
    struct NodeGeometry: Equatable {
        var id: DiagramNode.ID
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var isBackgroundContainer: Bool
        var isHidden: Bool
    }

    struct EdgeGeometry: Equatable {
        var id: DiagramEdge.ID
        var sourceNodeID: DiagramNode.ID
        var targetNodeID: DiagramNode.ID
        var style: ConnectorStyle
        var manualRoute: ManualConnectorRoute?
    }

    var nodes: [NodeGeometry]
    var edges: [EdgeGeometry]
    var options: ConnectorRoutingOptions

    init(board: Board, options: ConnectorRoutingOptions = ConnectorRoutingOptions(), sharedEdges: [EdgeGeometry]? = nil) {
        nodes = board.nodes.map {
            NodeGeometry(
                id: $0.id,
                x: $0.x,
                y: $0.y,
                width: $0.width,
                height: $0.height,
                isBackgroundContainer: $0.shape.isBackgroundContainer,
                isHidden: $0.isHidden
            )
        }
        edges = sharedEdges ?? board.edges.map {
            EdgeGeometry(
                id: $0.id,
                sourceNodeID: $0.sourceNodeID,
                targetNodeID: $0.targetNodeID,
                style: $0.style,
                manualRoute: $0.manualRoute
            )
        }
        self.options = options
    }
}

@MainActor
final class BoardRouteCache {
    private var previousEdges: [DiagramEdge] = []
    private var offsets: [DiagramEdge.ID: CGFloat] = [:]
    private(set) var lastRoutedEdgeCount = 0
    private var cachedKey: ConnectorRouteGeometryKey?
    private var cachedRoutes: [DiagramEdge.ID: ConnectorRoute] = [:]
    private(set) var recomputationCount = 0

    func routes(
        for board: Board,
        options: ConnectorRoutingOptions = ConnectorRoutingOptions()
    ) -> [DiagramEdge.ID: ConnectorRoute] {
        // Array equality takes the shared-storage fast path during pan, zoom and node drags.
        let key = ConnectorRouteGeometryKey(board: board, options: options,
                                            sharedEdges: previousEdges == board.edges ? cachedKey?.edges : nil)
        previousEdges = board.edges
        lastRoutedEdgeCount = 0
        if cachedKey == key { return cachedRoutes }

        let sameEdges = cachedKey?.edges == key.edges
        if !sameEdges { offsets = Self.parallelOffsets(board.edges) }
        var moved = Set<DiagramNode.ID>()
        var dirtyBounds = CGRect.null
        if let old = cachedKey, sameEdges, old.options == options,
           old.nodes.elementsEqual(key.nodes, by: { $0.id == $1.id }) {
            for (before, after) in zip(old.nodes, key.nodes) where before != after {
                moved.insert(after.id)
                for node in [before, after] where !node.isHidden && !node.isBackgroundContainer {
                    let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
                    if let padded = ConnectorRouter.inflatedObstacle(rect, options: options) {
                        dirtyBounds = dirtyBounds.union(padded)
                    }
                }
            }
        } else {
            cachedRoutes = [:]
        }
        lastRoutedEdgeCount = Self.updateRoutes(for: board, options: options, offsets: offsets,
                                                moved: moved, dirtyBounds: dirtyBounds, result: &cachedRoutes)
        cachedKey = key
        recomputationCount += 1
        return cachedRoutes
    }

    func route(
        for edgeID: DiagramEdge.ID,
        in board: Board,
        options: ConnectorRoutingOptions = ConnectorRoutingOptions()
    ) -> ConnectorRoute? {
        routes(for: board, options: options)[edgeID]
    }

    func invalidate() {
        previousEdges = []
        offsets = [:]
        cachedKey = nil
        cachedRoutes = [:]
    }

    private struct UnorderedPair: Hashable {
        var first: DiagramNode.ID
        var second: DiagramNode.ID

        init(_ a: DiagramNode.ID, _ b: DiagramNode.ID) {
            if a <= b {
                first = a
                second = b
            } else {
                first = b
                second = a
            }
        }
    }

    private nonisolated static func parallelOffsets(_ edges: [DiagramEdge]) -> [DiagramEdge.ID: CGFloat] {
        // Only allocate lists for pairs with multiple edges. Preserve board order in each list.
        var first: [UnorderedPair: Int] = [:]
        var parallel: [UnorderedPair: [Int]] = [:]
        first.reserveCapacity(edges.count)
        for (index, edge) in edges.enumerated() {
            let pair = UnorderedPair(edge.sourceNodeID, edge.targetNodeID)
            if let prior = first[pair] {
                parallel[pair, default: [prior]].append(index)
            } else {
                first[pair] = index
            }
        }
        var offsets: [DiagramEdge.ID: CGFloat] = [:]
        for indices in parallel.values {
            for (slot, index) in indices.enumerated() {
                let edge = edges[index]
                let centered = CGFloat(slot) - CGFloat(indices.count - 1) / 2
                offsets[edge.id] = centered * (edge.sourceNodeID <= edge.targetNodeID ? 24 : -24)
            }
        }
        return offsets
    }

    nonisolated static func computeRoutes(
        for board: Board,
        options: ConnectorRoutingOptions = ConnectorRoutingOptions()
    ) -> [DiagramEdge.ID: ConnectorRoute] {
        var result: [DiagramEdge.ID: ConnectorRoute] = [:]
        result.reserveCapacity(board.edges.count)
        _ = updateRoutes(for: board, options: options, offsets: parallelOffsets(board.edges),
                         moved: [], dirtyBounds: .null, result: &result)
        return result
    }

    private nonisolated static func updateRoutes(
        for board: Board, options: ConnectorRoutingOptions, offsets: [DiagramEdge.ID: CGFloat],
        moved: Set<DiagramNode.ID>, dirtyBounds: CGRect, result: inout [DiagramEdge.ID: ConnectorRoute]
    ) -> Int {
        let visibleNodes = board.nodes.filter { !$0.isHidden }
        let nodeRects = Dictionary(uniqueKeysWithValues: visibleNodes.map { node in
            (node.id, CGRect(x: node.x, y: node.y, width: node.width, height: node.height))
        })
        var obstacles: [(id: DiagramNode.ID, rect: CGRect)]?
        var count = 0
        for edge in board.edges {
            guard let source = nodeRects[edge.sourceNodeID], let target = nodeRects[edge.targetNodeID] else {
                result[edge.id] = nil
                continue
            }
            if !moved.isEmpty, !moved.contains(edge.sourceNodeID), !moved.contains(edge.targetNodeID) {
                guard edge.style == .orthogonal, edge.manualRoute?.waypoints.isEmpty != false,
                      dirtyBounds.intersects(ConnectorRouter.routingBounds(source, target, options: options))
                else { continue }
            }
            count += 1
            result[edge.id] = ConnectorRouter.route(
                style: edge.style, sourceRect: source, targetRect: target,
                manualRoute: edge.manualRoute, parallelOffset: offsets[edge.id] ?? 0, options: options
            ) { bounds in
                if obstacles == nil {
                    obstacles = visibleNodes.compactMap { node in
                        guard !node.shape.isBackgroundContainer, let rect = nodeRects[node.id],
                              let padded = ConnectorRouter.inflatedObstacle(rect, options: options) else { return nil }
                        return (node.id, padded)
                    }
                }
                var nearby: [CGRect] = []
                for obstacle in obstacles ?? [] where obstacle.rect.intersects(bounds)
                    && obstacle.id != edge.sourceNodeID && obstacle.id != edge.targetNodeID {
                    nearby.append(obstacle.rect)
                }
                return nearby
            }
        }
        return count
    }
}

struct LiveConnectionPreview {
    var startWorldPoint: CGPoint
    var endWorldPoint: CGPoint
    var kind: ConnectorKind
    var targetNodeID: DiagramNode.ID?
    var targetSide: ConnectorAnchorSide?
}

struct DropTemplatePreview {
    var template: ComponentTemplate
    var worldOrigin: CGPoint
}

struct BoardRenderOverlayState {
    var selectedNodeIDs: Set<DiagramNode.ID> = []
    var primarySelectedNodeID: DiagramNode.ID?
    var selectedEdgeID: DiagramEdge.ID?
    var selectedGroupID: DiagramGroup.ID?
    var connectionSourceNodeID: DiagramNode.ID?
    var hoveredNodeID: DiagramNode.ID?
    var hoveredPort: (nodeID: DiagramNode.ID, side: ConnectorAnchorSide)?
    var hoveredResizeHandle: ResizeHandle?
    var liveConnection: LiveConnectionPreview?
    var alignmentGuides: [AlignmentGuide] = []
    var dropPreview: DropTemplatePreview?
    var isInteractiveCanvas: Bool = false
    var viewportZoom: CGFloat = 1
    var symbolRenderScale: CGFloat = 2
}

enum BoardRenderer {
    static let labelFontSize: CGFloat = 11
    static let labelMaxTextWidth: CGFloat = 210
    static let labelMaxTextHeight: CGFloat = 44
    static let labelHorizontalPadding: CGFloat = 9
    static let labelVerticalPadding: CGFloat = 4
    static let labelGap: CGFloat = 8
    static let gridSpacing: CGFloat = 32
    static let elbowCornerRadius: CGFloat = 8
    static let lineJumpRadius: CGFloat = 6

    static func drawBoard(
        _ board: Board,
        routes: [DiagramEdge.ID: ConnectorRoute],
        overlay: BoardRenderOverlayState = BoardRenderOverlayState(),
        in context: CGContext
    ) {
        let visibleNodes = board.nodes.filter { !$0.isHidden }
        let foregroundObstacleRects = visibleNodes
            .filter { !$0.shape.isBackgroundContainer }
            .map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }

        // Layer 1: Persistent group frames & background container zones.
        for group in board.groups where group.showsFrame || overlay.selectedGroupID == group.id {
            drawGroupFrame(group, in: board, isSelected: overlay.selectedGroupID == group.id, zoom: overlay.viewportZoom)
        }

        for node in visibleNodes where node.shape.isBackgroundContainer {
            drawNode(node, overlay: overlay, in: context)
        }

        // Layer 2: Connectors (with rounded elbows, curves, arrows, line jumps, and labels).
        // The clip is in world coordinates. Include stroke and arrowhead overhang.
        let clip = overlay.isInteractiveCanvas ? context.boundingBoxOfClipPath.insetBy(dx: -32, dy: -32) : nil
        var priorVerticalSegments: [ConnectorSegment] = []
        for edge in board.edges {
            guard let route = routes[edge.id] else { continue }
            if let clip, edge.style == .straight, !edge.showsLabel || edge.label.isEmpty,
               let start = route.points.first, let end = route.points.last,
               max(start.x, end.x) < clip.minX || min(start.x, end.x) > clip.maxX ||
               max(start.y, end.y) < clip.minY || min(start.y, end.y) > clip.maxY {
                continue
            }
            drawEdge(
                edge,
                route: route,
                priorVerticalSegments: board.lineJumpsEnabled ? priorVerticalSegments : [],
                labelObstacleRects: foregroundObstacleRects,
                overlay: overlay,
                in: context
            )
            if board.lineJumpsEnabled && edge.style == .orthogonal {
                priorVerticalSegments.append(contentsOf: route.segments.filter { $0.axis == .vertical })
            }
        }

        // Layer 3: Foreground nodes (drawn once in user Z-order).
        for node in visibleNodes where !node.shape.isBackgroundContainer {
            drawNode(node, overlay: overlay, in: context)
        }

        // Layer 4: Interactive overlays.
        if let selectedEdgeID = overlay.selectedEdgeID,
           let edge = board.edges.first(where: { $0.id == selectedEdgeID }),
           edge.style == .orthogonal,
           let manualRoute = edge.manualRoute {
            drawManualRouteHandles(manualRoute, zoom: overlay.viewportZoom)
        }

        if overlay.isInteractiveCanvas {
            drawInteractivePorts(for: board, overlay: overlay)

            if !overlay.alignmentGuides.isEmpty {
                drawAlignmentGuides(overlay.alignmentGuides, zoom: overlay.viewportZoom, in: context)
            }

            if let liveConnection = overlay.liveConnection {
                drawLiveConnectionPreview(liveConnection, zoom: overlay.viewportZoom, in: context)
            }

            if let dropPreview = overlay.dropPreview {
                drawDropTemplatePreview(dropPreview, overlay: overlay, in: context)
            }
        }
    }

    static func groupFrameRect(for group: DiagramGroup, in board: Board) -> CGRect? {
        let nodeRects = board.nodes
            .filter { group.nodeIDs.contains($0.id) && !$0.isHidden }
            .map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }

        guard var bounds = nodeRects.first else { return nil }
        for rect in nodeRects.dropFirst() {
            bounds = bounds.union(rect)
        }
        return bounds.insetBy(dx: -18, dy: -18)
    }

    static func drawWorldGrid(
        in worldRect: CGRect,
        alpha: CGFloat = 0.28,
        lineWidth: CGFloat = 1,
        in context: CGContext
    ) {
        _ = lineWidth
        let firstX = floor(worldRect.minX / gridSpacing) * gridSpacing
        let lastX = worldRect.maxX
        let firstY = floor(worldRect.minY / gridSpacing) * gridSpacing
        let lastY = worldRect.maxY
        let dotDiameter: CGFloat = 2.2
        let radius = dotDiameter / 2

        context.saveGState()
        defer { context.restoreGState() }

        context.setFillColor(NSColor.secondaryLabelColor.withAlphaComponent(alpha).cgColor)

        guard lastX.isFinite, lastY.isFinite,
              lastX + gridSpacing > lastX, lastY + gridSpacing > lastY,
              firstX + gridSpacing > firstX, firstY + gridSpacing > firstY else { return }
        var x = firstX
        while x <= lastX {
            var y = firstY
            while y <= lastY {
                context.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: dotDiameter, height: dotDiameter))
                y += gridSpacing
            }
            x += gridSpacing
        }

        context.fillPath()
    }

    static func connectorLabelSize(for text: String) -> CGSize {
        let attributes = connectorLabelAttributes(selected: false)
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: labelMaxTextWidth, height: labelMaxTextHeight),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        ).size

        return CGSize(
            width: ceil(measured.width) + labelHorizontalPadding * 2,
            height: ceil(measured.height) + labelVerticalPadding * 2
        )
    }

    static func connectorLabelRect(
        for edge: DiagramEdge,
        route: ConnectorRoute,
        obstacleRects: [CGRect]
    ) -> CGRect? {
        guard edge.showsLabel else { return nil }
        let trimmed = edge.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let size = connectorLabelSize(for: trimmed)
        let center = ConnectorRouter.labelCenter(
            for: route,
            labelSize: size,
            avoiding: obstacleRects,
            gap: labelGap
        )
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    static func worldResizeHandleRect(for nodeRect: CGRect, handle: ResizeHandle = .topRight, zoom: CGFloat) -> CGRect {
        let safeZoom = max(zoom, 0.25)
        let size = max(8 / safeZoom, 6)
        let center = handle.anchorPoint(in: nodeRect)
        return CGRect(
            x: center.x - size / 2,
            y: center.y - size / 2,
            width: size,
            height: size
        )
    }

    static func worldResizeHandleHitRect(for nodeRect: CGRect, handle: ResizeHandle, zoom: CGFloat) -> CGRect {
        let safeZoom = max(zoom, 0.25)
        let size = max(14 / safeZoom, 10)
        let center = handle.anchorPoint(in: nodeRect)
        return CGRect(
            x: center.x - size / 2,
            y: center.y - size / 2,
            width: size,
            height: size
        )
    }

    static func worldConnectionPortCenter(for nodeRect: CGRect, side: ConnectorAnchorSide, zoom: CGFloat) -> CGPoint {
        let safeZoom = max(zoom, 0.25)
        let outwardOffset = 14 / safeZoom
        let anchor = side.anchorPoint(in: nodeRect)
        switch side {
        case .left:
            return CGPoint(x: anchor.x - outwardOffset, y: anchor.y)
        case .right:
            return CGPoint(x: anchor.x + outwardOffset, y: anchor.y)
        case .top:
            return CGPoint(x: anchor.x, y: anchor.y + outwardOffset)
        case .bottom:
            return CGPoint(x: anchor.x, y: anchor.y - outwardOffset)
        }
    }

    static func worldConnectionPortHitRadius(zoom: CGFloat) -> CGFloat {
        let safeZoom = max(zoom, 0.25)
        return max(9 / safeZoom, 7)
    }

    static func nodeTitleRect(for node: DiagramNode) -> CGRect {
        let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
        return nodeTitleRect(in: rect, shape: node.shape)
    }

    static func nodeSubtitleRect(for node: DiagramNode) -> CGRect {
        let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
        return nodeSubtitleRect(in: rect, shape: node.shape)
    }

    nonisolated static func nodeTitleRect(in rect: CGRect, shape: NodeShape = .roundedCard) -> CGRect {
        switch shape {
        case .container:
            let headerHeight: CGFloat = 34
            return CGRect(x: rect.minX + 42, y: rect.maxY - headerHeight + 6, width: max(rect.width - 56, 10), height: 22)
        case .diamond:
            let insetX = rect.width * 0.18
            return CGRect(x: rect.minX + insetX, y: rect.midY + 1, width: max(rect.width - insetX * 2, 10), height: 22)
        case .cylinder:
            let capHeight = min(max(rect.height * 0.16, 14), 24)
            let bodyMidY = rect.minY + (rect.height - capHeight) / 2
            return CGRect(x: rect.minX + 60, y: bodyMidY + 2, width: max(rect.width - 74, 10), height: 22)
        case .text:
            return CGRect(x: rect.minX + 8, y: rect.midY + 2, width: max(rect.width - 16, 10), height: 24)
        case .roundedCard, .rectangle, .pill, .callout:
            let expanded = rect.height > 120
            let topTextY = rect.maxY - 38
            let textX = rect.minX + (shape == .pill ? 62 : 66)
            let rightMargin: CGFloat = shape == .callout ? 28 : 16
            let textWidth = max(rect.width - (textX - rect.minX) - rightMargin, 10)
            return expanded
                ? CGRect(x: textX, y: topTextY, width: textWidth, height: 22)
                : CGRect(x: textX, y: rect.midY + 2, width: textWidth, height: 22)
        }
    }

    nonisolated static func nodeSubtitleRect(in rect: CGRect, shape: NodeShape = .roundedCard) -> CGRect {
        switch shape {
        case .container:
            let headerHeight: CGFloat = 34
            return CGRect(x: rect.minX + 14, y: rect.maxY - headerHeight - 22, width: max(rect.width - 28, 10), height: 18)
        case .diamond:
            let insetX = rect.width * 0.18
            return CGRect(x: rect.minX + insetX, y: rect.midY - 19, width: max(rect.width - insetX * 2, 10), height: 18)
        case .cylinder:
            let capHeight = min(max(rect.height * 0.16, 14), 24)
            let bodyMidY = rect.minY + (rect.height - capHeight) / 2
            return CGRect(x: rect.minX + 60, y: bodyMidY - 20, width: max(rect.width - 74, 10), height: 18)
        case .text:
            return CGRect(x: rect.minX + 8, y: rect.midY - 20, width: max(rect.width - 16, 10), height: 18)
        case .roundedCard, .rectangle, .pill, .callout:
            let expanded = rect.height > 120
            let topTextY = rect.maxY - 38
            let textX = rect.minX + (shape == .pill ? 62 : 66)
            let rightMargin: CGFloat = shape == .callout ? 28 : 16
            let textWidth = max(rect.width - (textX - rect.minX) - rightMargin, 10)
            return expanded
                ? CGRect(x: textX, y: topTextY - 24, width: textWidth, height: 18)
                : CGRect(x: textX, y: rect.midY - 22, width: textWidth, height: 18)
        }
    }

    static func nsColor(for tint: NodeTint) -> NSColor {
        switch tint {
        case .blue: .systemBlue
        case .green: .systemGreen
        case .orange: .systemOrange
        case .purple: .systemPurple
        case .red: .systemRed
        case .gray: .systemGray
        }
    }

    static func nsColor(for kind: ConnectorKind) -> NSColor {
        switch kind {
        case .generic:
            NSColor.secondaryLabelColor.withAlphaComponent(0.66)
        case .ethernet:
            NSColor.systemBlue.withAlphaComponent(0.82)
        case .wifi:
            NSColor.systemTeal.withAlphaComponent(0.82)
        case .fiber:
            NSColor.systemPink.withAlphaComponent(0.84)
        case .vpn:
            NSColor.systemPurple.withAlphaComponent(0.82)
        case .power:
            NSColor.systemGreen.withAlphaComponent(0.84)
        case .dependency:
            NSColor.secondaryLabelColor.withAlphaComponent(0.48)
        }
    }

    static func wrappedLines(for text: String, maxWidth: CGFloat, font: NSFont, maxLines: Int? = nil) -> [String] {
        let paragraphs = text.components(separatedBy: .newlines)
        var lines: [String] = []
        let attributes: [NSAttributedString.Key: Any] = [.font: font]

        for paragraph in paragraphs {
            let words = paragraph.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            if words.isEmpty {
                lines.append("")
                continue
            }

            var currentLine = ""
            for word in words {
                let candidate = currentLine.isEmpty ? word : "\(currentLine) \(word)"
                let candidateWidth = (candidate as NSString).size(withAttributes: attributes).width
                if candidateWidth <= maxWidth || currentLine.isEmpty {
                    currentLine = candidate
                } else {
                    lines.append(currentLine)
                    currentLine = word
                }
            }
            if !currentLine.isEmpty {
                lines.append(currentLine)
            }
        }

        if let maxLines, lines.count > maxLines {
            var clipped = Array(lines.prefix(maxLines))
            if var last = clipped.last, !last.hasSuffix("…") {
                while !last.isEmpty && ((last + "…") as NSString).size(withAttributes: attributes).width > maxWidth {
                    last.removeLast()
                }
                clipped[maxLines - 1] = last.trimmingCharacters(in: .whitespaces) + "…"
            }
            return clipped
        }

        return lines
    }

    // MARK: - Connector Drawing

    private static func drawEdge(
        _ edge: DiagramEdge,
        route: ConnectorRoute,
        priorVerticalSegments: [ConnectorSegment],
        labelObstacleRects: [CGRect],
        overlay: BoardRenderOverlayState,
        in context: CGContext
    ) {
        let selected = overlay.selectedEdgeID == edge.id
        let strokeColor = selected ? NSColor.controlAccentColor : nsColor(for: edge.kind)
        let safeZoom = max(overlay.viewportZoom, 0.25)

        context.saveGState()
        defer { context.restoreGState() }

        let baseWidth = selected ? edge.kind.lineWidth + 1 : edge.kind.lineWidth
        let effectiveLineWidth = max(baseWidth, 1.0 / safeZoom)
        context.setStrokeColor(strokeColor.cgColor)
        context.setLineWidth(effectiveLineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let dashPattern = edge.kind.dashPattern()
        if !dashPattern.isEmpty {
            context.setLineDash(phase: 0, lengths: dashPattern)
        }

        if let curve = route.cubicCurve {
            context.move(to: curve.start)
            context.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2)
            context.strokePath()
        } else if edge.style == .orthogonal, route.points.count >= 2 {
            strokeOrthogonalPath(route.points, priorVerticalSegments: priorVerticalSegments, in: context)
        } else if route.points.count >= 2 {
            context.move(to: route.start)
            for point in route.points.dropFirst() {
                context.addLine(to: point)
            }
            context.strokePath()
        }

        // Clear dash pattern before drawing arrowheads.
        context.setLineDash(phase: 0, lengths: [])

        if edge.endArrow != .none {
            drawArrowhead(
                style: edge.endArrow,
                from: route.arrowStart,
                to: route.end,
                color: strokeColor,
                lineWidth: effectiveLineWidth,
                in: context
            )
        }

        if edge.startArrow != .none {
            drawArrowhead(
                style: edge.startArrow,
                from: route.startArrowFrom,
                to: route.start,
                color: strokeColor,
                lineWidth: effectiveLineWidth,
                in: context
            )
        }

        if let labelRect = connectorLabelRect(for: edge, route: route, obstacleRects: labelObstacleRects) {
            drawLabel(edge.label.trimmingCharacters(in: .whitespacesAndNewlines), in: labelRect, selected: selected)
        }
    }

    private static func strokeOrthogonalPath(
        _ points: [CGPoint],
        priorVerticalSegments: [ConnectorSegment],
        in context: CGContext
    ) {
        guard points.count >= 2 else { return }

        context.beginPath()
        context.move(to: points[0])

        for index in 0..<(points.count - 1) {
            let start = points[index]
            let end = points[index + 1]
            let isFirst = index == 0
            let isLast = index == points.count - 2

            let segLen = hypot(end.x - start.x, end.y - start.y)
            let startTrim: CGFloat = isFirst ? 0 : min(elbowCornerRadius, segLen * 0.45)
            let endTrim: CGFloat = isLast ? 0 : min(elbowCornerRadius, segLen * 0.45)

            let dx = end.x - start.x
            let dy = end.y - start.y
            let ux = segLen > 0 ? dx / segLen : 0
            let uy = segLen > 0 ? dy / segLen : 0

            let trimmedStart = CGPoint(x: start.x + ux * startTrim, y: start.y + uy * startTrim)
            let trimmedEnd = CGPoint(x: end.x - ux * endTrim, y: end.y - uy * endTrim)

            if !isFirst {
                context.addQuadCurve(to: trimmedStart, control: start)
            }

            let segment = ConnectorSegment(start: start, end: end)
            if segment.axis == .horizontal, !priorVerticalSegments.isEmpty {
                let crossingXs = ConnectorCrossingDetector.horizontalCrossingXs(
                    for: segment,
                    against: priorVerticalSegments,
                    endClearance: max(12, max(startTrim, endTrim) + lineJumpRadius + 2)
                )
                if !crossingXs.isEmpty {
                    let orderedXs = dx >= 0 ? crossingXs : crossingXs.reversed()
                    for crossX in orderedXs {
                        let beforeJump = CGPoint(x: crossX + (dx >= 0 ? -lineJumpRadius : lineJumpRadius), y: start.y)
                        context.addLine(to: beforeJump)
                        context.addArc(
                            center: CGPoint(x: crossX, y: start.y),
                            radius: lineJumpRadius,
                            startAngle: dx >= 0 ? .pi : 0,
                            endAngle: dx >= 0 ? 0 : .pi,
                            clockwise: dx >= 0
                        )
                    }
                }
            }

            context.addLine(to: trimmedEnd)
        }

        context.strokePath()
    }

    private static func drawArrowhead(
        style: ConnectorArrowStyle,
        from start: CGPoint,
        to end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let length: CGFloat = 10
        let spread = CGFloat.pi / 7

        switch style {
        case .none:
            return
        case .filled:
            let first = CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread))
            let second = CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread))
            context.setFillColor(color.cgColor)
            context.beginPath()
            context.move(to: end)
            context.addLine(to: first)
            context.addLine(to: second)
            context.closePath()
            context.fillPath()
        case .open:
            let first = CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread))
            let second = CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread))
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(lineWidth)
            context.beginPath()
            context.move(to: first)
            context.addLine(to: end)
            context.addLine(to: second)
            context.strokePath()
        case .diamond:
            let halfLen: CGFloat = 6.5
            let halfW: CGFloat = 4.5
            let mid = CGPoint(x: end.x - halfLen * cos(angle), y: end.y - halfLen * sin(angle))
            let back = CGPoint(x: end.x - halfLen * 2 * cos(angle), y: end.y - halfLen * 2 * sin(angle))
            let left = CGPoint(x: mid.x - halfW * sin(angle), y: mid.y + halfW * cos(angle))
            let right = CGPoint(x: mid.x + halfW * sin(angle), y: mid.y - halfW * cos(angle))
            context.setFillColor(color.cgColor)
            context.beginPath()
            context.move(to: end)
            context.addLine(to: left)
            context.addLine(to: back)
            context.addLine(to: right)
            context.closePath()
            context.fillPath()
        case .circle:
            let radius: CGFloat = 4
            let center = CGPoint(x: end.x - radius * cos(angle), y: end.y - radius * sin(angle))
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }

    private static func connectorLabelAttributes(selected: Bool) -> [NSAttributedString.Key: Any] {
        let font = NSFont.systemFont(ofSize: labelFontSize, weight: .medium)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        paragraphStyle.lineBreakMode = .byWordWrapping

        return [
            .font: font,
            .foregroundColor: selected ? NSColor.controlAccentColor : NSColor.secondaryLabelColor,
            .paragraphStyle: paragraphStyle
        ]
    }

    private static func drawLabel(_ text: String, in labelRect: CGRect, selected: Bool) {
        let backgroundPath = NSBezierPath(roundedRect: labelRect, xRadius: 7, yRadius: 7)
        NSColor.textBackgroundColor.withAlphaComponent(0.94).setFill()
        backgroundPath.fill()

        (selected ? NSColor.controlAccentColor.withAlphaComponent(0.55) : NSColor.separatorColor.withAlphaComponent(0.45)).setStroke()
        backgroundPath.lineWidth = 1
        backgroundPath.stroke()

        let textRect = labelRect.insetBy(dx: labelHorizontalPadding, dy: labelVerticalPadding)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: textRect).addClip()
        text.draw(in: textRect, withAttributes: connectorLabelAttributes(selected: selected))
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Group Frame Drawing

    private static func drawGroupFrame(_ group: DiagramGroup, in board: Board, isSelected: Bool, zoom: CGFloat) {
        guard let frameRect = groupFrameRect(for: group, in: board) else { return }
        let safeZoom = max(zoom, 0.25)
        let tintColor = nsColor(for: group.tint)
        let accentColor = isSelected ? NSColor.controlAccentColor : tintColor

        let path = NSBezierPath(roundedRect: frameRect, xRadius: 14, yRadius: 14)
        tintColor.withAlphaComponent(isSelected ? 0.11 : 0.06).setFill()
        path.fill()

        let dashPattern: [CGFloat] = [6, 4]
        path.setLineDash(dashPattern, count: dashPattern.count, phase: 0)
        accentColor.withAlphaComponent(isSelected ? 0.78 : 0.42).setStroke()
        path.lineWidth = (isSelected ? 1.8 : 1.2) / safeZoom
        path.stroke()

        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: accentColor
        ]
        let textSize = (group.name as NSString).size(withAttributes: attributes)
        let padding = CGSize(width: 8, height: 4)
        let origin = CGPoint(x: frameRect.minX + 12, y: frameRect.maxY)
        let labelRect = CGRect(
            x: origin.x,
            y: origin.y - textSize.height / 2 - padding.height,
            width: textSize.width + padding.width * 2,
            height: textSize.height + padding.height * 2
        )

        let backgroundPath = NSBezierPath(roundedRect: labelRect, xRadius: 6, yRadius: 6)
        NSColor.textBackgroundColor.withAlphaComponent(0.96).setFill()
        backgroundPath.fill()
        accentColor.withAlphaComponent(isSelected ? 0.65 : 0.35).setStroke()
        backgroundPath.lineWidth = 1 / safeZoom
        backgroundPath.stroke()

        group.name.draw(in: labelRect.insetBy(dx: padding.width, dy: padding.height), withAttributes: attributes)
    }

    // MARK: - Node Shape & Style Drawing

    static func nodeFillColor(for node: DiagramNode) -> NSColor? {
        let tintColor = nsColor(for: node.tint)
        switch node.fillStyle {
        case .standard, .accentBar:
            return node.shape == .container ? tintColor.withAlphaComponent(0.07) : .windowBackgroundColor
        case .tinted:
            return tintColor.withAlphaComponent(node.shape == .container ? 0.09 : 0.14)
        case .solid:
            return tintColor.withAlphaComponent(node.shape == .container ? 0.16 : 0.92)
        case .none:
            return nil
        }
    }

    static func nodeStrokeColor(for node: DiagramNode) -> NSColor? {
        guard node.borderStyle != .none else { return nil }
        let tintColor = nsColor(for: node.tint)
        switch node.fillStyle {
        case .standard, .accentBar:
            return node.shape == .container
                ? tintColor.withAlphaComponent(0.45)
                : NSColor.separatorColor.withAlphaComponent(0.48)
        case .tinted:
            return tintColor.withAlphaComponent(0.48)
        case .solid:
            return tintColor.withAlphaComponent(0.95)
        case .none:
            return tintColor.withAlphaComponent(0.42)
        }
    }

    private static func drawNode(_ node: DiagramNode, overlay: BoardRenderOverlayState, in context: CGContext) {
        let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
        let selected = overlay.selectedNodeIDs.contains(node.id)
        let pendingConnection = overlay.connectionSourceNodeID == node.id
        let safeZoom = max(overlay.viewportZoom, 0.25)

        let shapePath = bezierPath(for: node.shape, in: rect)

        if node.shape != .text {
            context.saveGState()
            if node.hasShadow && !node.shape.isBackgroundContainer {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
                shadow.shadowOffset = NSSize(width: 0, height: -4)
                shadow.shadowBlurRadius = 10
                shadow.set()
            }

            if let fill = nodeFillColor(for: node) {
                fill.setFill()
                shapePath.fill()
            }
            context.restoreGState()

            // Optional Accent Bar (left vertical tint stripe clipped to card shape).
            if node.fillStyle == .accentBar, node.shape == .roundedCard || node.shape == .rectangle {
                NSGraphicsContext.saveGraphicsState()
                shapePath.addClip()
                nsColor(for: node.tint).setFill()
                CGRect(x: rect.minX, y: rect.minY, width: 4.5, height: rect.height).fill()
                NSGraphicsContext.restoreGraphicsState()
            }

            // Container header band.
            if node.shape == .container {
                let headerHeight: CGFloat = 34
                NSGraphicsContext.saveGraphicsState()
                shapePath.addClip()
                let headerRect = CGRect(x: rect.minX, y: rect.maxY - headerHeight, width: rect.width, height: headerHeight)
                nsColor(for: node.tint).withAlphaComponent(0.15).setFill()
                headerRect.fill()

                let divider = NSBezierPath()
                divider.move(to: CGPoint(x: rect.minX, y: rect.maxY - headerHeight))
                divider.line(to: CGPoint(x: rect.maxX, y: rect.maxY - headerHeight))
                nsColor(for: node.tint).withAlphaComponent(0.28).setStroke()
                divider.lineWidth = 1
                divider.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }

            // Cylinder top cap rim.
            if node.shape == .cylinder {
                let capHeight = min(max(rect.height * 0.16, 14), 24)
                let topOval = NSBezierPath(ovalIn: CGRect(x: rect.minX, y: rect.maxY - capHeight, width: rect.width, height: capHeight))
                nsColor(for: node.tint).withAlphaComponent(node.fillStyle == .solid ? 0.25 : 0.12).setFill()
                topOval.fill()
                if let stroke = nodeStrokeColor(for: node) {
                    stroke.setStroke()
                    topOval.lineWidth = max(1, 1 / safeZoom)
                    topOval.stroke()
                }
            }

            // Callout dog-ear corner crease.
            if node.shape == .callout {
                let fold: CGFloat = 16
                let foldPath = NSBezierPath()
                foldPath.move(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
                foldPath.line(to: CGPoint(x: rect.maxX - fold, y: rect.maxY - fold))
                foldPath.line(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
                foldPath.close()
                nsColor(for: node.tint).withAlphaComponent(0.22).setFill()
                foldPath.fill()
                if let stroke = nodeStrokeColor(for: node) {
                    stroke.setStroke()
                    foldPath.lineWidth = max(1, 1 / safeZoom)
                    foldPath.stroke()
                }
            }

            // Border stroke.
            if let stroke = nodeStrokeColor(for: node) {
                if node.borderStyle == .dashed {
                    let dash: [CGFloat] = [6, 4]
                    shapePath.setLineDash(dash, count: dash.count, phase: 0)
                }
                stroke.setStroke()
                shapePath.lineWidth = max(node.shape == .container ? 1.25 : 1, 1 / safeZoom)
                shapePath.stroke()
            }
        }

        if selected || pendingConnection || overlay.liveConnection?.targetNodeID == node.id {
            let inset = 4 / safeZoom
            let selectionPath = NSBezierPath(
                roundedRect: rect.insetBy(dx: -inset, dy: -inset),
                xRadius: 10 + inset,
                yRadius: 10 + inset
            )
            let ringColor: NSColor = (pendingConnection || overlay.liveConnection?.targetNodeID == node.id)
                ? .systemGreen
                : .controlAccentColor
            ringColor.setStroke()
            selectionPath.lineWidth = 2 / safeZoom
            selectionPath.stroke()
        }

        drawNodeContent(node, in: rect, symbolRenderScale: overlay.symbolRenderScale)

        if selected, overlay.primarySelectedNodeID == node.id {
            if node.isLocked {
                let badgeSize = max(18 / safeZoom, 14)
                let badgeRect = CGRect(x: rect.maxX - badgeSize - 6, y: rect.maxY - badgeSize - 6, width: badgeSize, height: badgeSize)
                let badgePath = NSBezierPath(ovalIn: badgeRect)
                NSColor.textBackgroundColor.withAlphaComponent(0.95).setFill()
                badgePath.fill()
                NSColor.controlAccentColor.setStroke()
                badgePath.lineWidth = 1.2 / safeZoom
                badgePath.stroke()
                drawSymbol("lock.fill", tint: .controlAccentColor, in: badgeRect.insetBy(dx: 3, dy: 3), pointSize: 10, renderScale: overlay.symbolRenderScale)
            } else {
                drawResizeHandles(for: rect, zoom: safeZoom, hoveredHandle: overlay.hoveredResizeHandle)
            }
        }
    }

    static func bezierPath(for shape: NodeShape, in rect: CGRect) -> NSBezierPath {
        switch shape {
        case .roundedCard, .container:
            return NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        case .rectangle, .text:
            return NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        case .pill:
            let radius = min(rect.width, rect.height) / 2
            return NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        case .diamond:
            let path = NSBezierPath()
            path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.line(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.line(to: CGPoint(x: rect.midX, y: rect.minY))
            path.line(to: CGPoint(x: rect.minX, y: rect.midY))
            path.close()
            return path
        case .cylinder:
            let capHeight = min(max(rect.height * 0.16, 14), 24)
            let halfCap = capHeight / 2
            let path = NSBezierPath()
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY - halfCap))
            path.curve(
                to: CGPoint(x: rect.maxX, y: rect.maxY - halfCap),
                controlPoint1: CGPoint(x: rect.minX, y: rect.maxY + halfCap * 0.35),
                controlPoint2: CGPoint(x: rect.maxX, y: rect.maxY + halfCap * 0.35)
            )
            path.line(to: CGPoint(x: rect.maxX, y: rect.minY + halfCap))
            path.curve(
                to: CGPoint(x: rect.minX, y: rect.minY + halfCap),
                controlPoint1: CGPoint(x: rect.maxX, y: rect.minY - halfCap * 0.35),
                controlPoint2: CGPoint(x: rect.minX, y: rect.minY - halfCap * 0.35)
            )
            path.close()
            return path
        case .callout:
            let fold: CGFloat = 16
            let r: CGFloat = 8
            let path = NSBezierPath()
            path.move(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.line(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
            path.line(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
            path.line(to: CGPoint(x: rect.maxX, y: rect.minY + r))
            path.curve(to: CGPoint(x: rect.maxX - r, y: rect.minY), controlPoint1: CGPoint(x: rect.maxX, y: rect.minY), controlPoint2: CGPoint(x: rect.maxX, y: rect.minY))
            path.line(to: CGPoint(x: rect.minX + r, y: rect.minY))
            path.curve(to: CGPoint(x: rect.minX, y: rect.minY + r), controlPoint1: CGPoint(x: rect.minX, y: rect.minY), controlPoint2: CGPoint(x: rect.minX, y: rect.minY))
            path.line(to: CGPoint(x: rect.minX, y: rect.maxY - r))
            path.curve(to: CGPoint(x: rect.minX + r, y: rect.maxY), controlPoint1: CGPoint(x: rect.minX, y: rect.maxY), controlPoint2: CGPoint(x: rect.minX, y: rect.maxY))
            path.close()
            return path
        }
    }

    private static func drawNodeContent(_ node: DiagramNode, in rect: CGRect, symbolRenderScale: CGFloat) {
        let isSolidForeground = node.fillStyle == .solid && !node.shape.isBackgroundContainer
        let titleColor: NSColor = isSolidForeground ? .white : .labelColor
        let subtitleColor: NSColor = isSolidForeground ? NSColor.white.withAlphaComponent(0.84) : .secondaryLabelColor
        let iconTint: NSColor = isSolidForeground ? .white : nsColor(for: node.tint)

        let titleRect = nodeTitleRect(in: rect, shape: node.shape)
        let subtitleRect = nodeSubtitleRect(in: rect, shape: node.shape)

        switch node.shape {
        case .text:
            drawText(
                node.title,
                in: titleRect,
                font: .systemFont(ofSize: 16, weight: .bold),
                color: titleColor,
                alignment: .left
            )
            if !node.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                drawText(
                    node.subtitle,
                    in: subtitleRect,
                    font: .systemFont(ofSize: 12, weight: .regular),
                    color: subtitleColor,
                    alignment: .left
                )
            }
            return

        case .diamond:
            drawText(
                node.title,
                in: titleRect,
                font: .systemFont(ofSize: 13, weight: .semibold),
                color: titleColor,
                alignment: .center
            )
            drawText(
                node.subtitle,
                in: subtitleRect,
                font: .systemFont(ofSize: 10.5, weight: .regular),
                color: subtitleColor,
                alignment: .center
            )
            return

        case .container:
            let headerHeight: CGFloat = 34
            let iconRect = CGRect(x: rect.minX + 12, y: rect.maxY - headerHeight + 7, width: 20, height: 20)
            drawSymbol(node.symbolName, tint: iconTint, in: iconRect, pointSize: 14, renderScale: symbolRenderScale)
            drawText(
                node.title,
                in: titleRect,
                font: .systemFont(ofSize: 13, weight: .semibold),
                color: titleColor,
                alignment: .left
            )
            if !node.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                drawText(
                    node.subtitle,
                    in: subtitleRect,
                    font: .systemFont(ofSize: 10.5, weight: .regular),
                    color: subtitleColor,
                    alignment: .left
                )
            }
            return

        case .cylinder:
            let capHeight = min(max(rect.height * 0.16, 14), 24)
            let bodyMidY = rect.minY + (rect.height - capHeight) / 2
            let iconRect = CGRect(x: rect.minX + 14, y: bodyMidY - 18, width: 36, height: 36)
            drawSymbol(node.symbolName, tint: iconTint, in: iconRect, pointSize: 22, renderScale: symbolRenderScale)
            drawText(node.title, in: titleRect, font: .systemFont(ofSize: 14, weight: .semibold), color: titleColor)
            drawText(node.subtitle, in: subtitleRect, font: .systemFont(ofSize: 11, weight: .regular), color: subtitleColor)
            return

        case .roundedCard, .rectangle, .pill, .callout:
            let expanded = rect.height > 120
            let topTextY = rect.maxY - 38
            let iconX = rect.minX + (node.fillStyle == .accentBar ? 16 : 14)
            let iconRect = expanded
                ? CGRect(x: iconX, y: topTextY - 18, width: 40, height: 40)
                : CGRect(x: iconX, y: rect.midY - 20, width: 40, height: 40)
            drawSymbol(
                node.symbolName,
                tint: iconTint,
                in: iconRect,
                pointSize: 24,
                renderScale: symbolRenderScale
            )
            drawText(
                node.title,
                in: titleRect,
                font: .systemFont(ofSize: 14, weight: .semibold),
                color: titleColor
            )
            drawText(
                node.subtitle,
                in: subtitleRect,
                font: .systemFont(ofSize: 11, weight: .regular),
                color: subtitleColor
            )

            let trimmedNotes = node.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            guard expanded, !trimmedNotes.isEmpty else { return }

            let notesRect = CGRect(
                x: rect.minX + 14,
                y: rect.minY + 16,
                width: max(rect.width - 28, 10),
                height: max(subtitleRect.minY - rect.minY - 24, 0)
            )
            guard notesRect.height >= 28 else { return }

            drawMultilineText(
                trimmedNotes,
                in: notesRect,
                font: .systemFont(ofSize: 11, weight: .regular),
                color: subtitleColor
            )
        }
    }

    private static func drawResizeHandles(for rect: CGRect, zoom: CGFloat, hoveredHandle: ResizeHandle?) {
        for handle in ResizeHandle.allCases {
            let handleRect = worldResizeHandleRect(for: rect, handle: handle, zoom: zoom)
            let isHovered = hoveredHandle == handle
            let drawRect = isHovered ? handleRect.insetBy(dx: -1 / zoom, dy: -1 / zoom) : handleRect
            let cornerRadius = (handle.isCorner ? 2.5 : 2.0) / zoom
            let path = NSBezierPath(roundedRect: drawRect, xRadius: cornerRadius, yRadius: cornerRadius)

            (isHovered ? NSColor.controlAccentColor : NSColor.textBackgroundColor).setFill()
            path.fill()

            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1.5 / zoom
            path.stroke()
        }
    }

    private static func drawInteractivePorts(for board: Board, overlay: BoardRenderOverlayState) {
        let safeZoom = max(overlay.viewportZoom, 0.25)
        var nodeIDsToShow: Set<DiagramNode.ID> = []
        if let hovered = overlay.hoveredNodeID {
            nodeIDsToShow.insert(hovered)
        }
        if let primary = overlay.primarySelectedNodeID {
            nodeIDsToShow.insert(primary)
        }
        if let target = overlay.liveConnection?.targetNodeID {
            nodeIDsToShow.insert(target)
        }

        guard !nodeIDsToShow.isEmpty else { return }

        let radius = 4.5 / safeZoom
        for node in board.nodes where nodeIDsToShow.contains(node.id) {
            let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
            let isLiveTarget = overlay.liveConnection?.targetNodeID == node.id

            for side in ConnectorAnchorSide.allCases {
                let center = worldConnectionPortCenter(for: rect, side: side, zoom: safeZoom)
                let isHovered = overlay.hoveredPort?.nodeID == node.id && overlay.hoveredPort?.side == side
                let isSnappedTarget = isLiveTarget && overlay.liveConnection?.targetSide == side
                let active = isHovered || isSnappedTarget
                let effectiveRadius = active ? radius * 1.3 : radius
                let portRect = CGRect(
                    x: center.x - effectiveRadius,
                    y: center.y - effectiveRadius,
                    width: effectiveRadius * 2,
                    height: effectiveRadius * 2
                )
                let dotPath = NSBezierPath(ovalIn: portRect)
                let accent: NSColor = isSnappedTarget ? .systemGreen : .controlAccentColor

                (active ? accent : NSColor.textBackgroundColor).setFill()
                dotPath.fill()

                accent.withAlphaComponent(active ? 1.0 : 0.72).setStroke()
                dotPath.lineWidth = 1.5 / safeZoom
                dotPath.stroke()
            }
        }
    }

    private static func drawAlignmentGuides(_ guides: [AlignmentGuide], zoom: CGFloat, in context: CGContext) {
        let safeZoom = max(zoom, 0.25)
        context.saveGState()
        defer { context.restoreGState() }

        let guideColor = NSColor.systemPink.withAlphaComponent(0.85)
        context.setStrokeColor(guideColor.cgColor)
        context.setLineWidth(1 / safeZoom)
        context.setLineDash(phase: 0, lengths: [4 / safeZoom, 3 / safeZoom])

        let tickLength = 4 / safeZoom
        for guide in guides {
            switch guide.axis {
            case .vertical:
                context.move(to: CGPoint(x: guide.coordinate, y: guide.start))
                context.addLine(to: CGPoint(x: guide.coordinate, y: guide.end))
                context.strokePath()

                context.setLineDash(phase: 0, lengths: [])
                context.move(to: CGPoint(x: guide.coordinate - tickLength, y: guide.start))
                context.addLine(to: CGPoint(x: guide.coordinate + tickLength, y: guide.start))
                context.move(to: CGPoint(x: guide.coordinate - tickLength, y: guide.end))
                context.addLine(to: CGPoint(x: guide.coordinate + tickLength, y: guide.end))
                context.strokePath()
                context.setLineDash(phase: 0, lengths: [4 / safeZoom, 3 / safeZoom])
            case .horizontal:
                context.move(to: CGPoint(x: guide.start, y: guide.coordinate))
                context.addLine(to: CGPoint(x: guide.end, y: guide.coordinate))
                context.strokePath()

                context.setLineDash(phase: 0, lengths: [])
                context.move(to: CGPoint(x: guide.start, y: guide.coordinate - tickLength))
                context.addLine(to: CGPoint(x: guide.start, y: guide.coordinate + tickLength))
                context.move(to: CGPoint(x: guide.end, y: guide.coordinate - tickLength))
                context.addLine(to: CGPoint(x: guide.end, y: guide.coordinate + tickLength))
                context.strokePath()
                context.setLineDash(phase: 0, lengths: [4 / safeZoom, 3 / safeZoom])
            }
        }
    }

    private static func drawLiveConnectionPreview(_ preview: LiveConnectionPreview, zoom: CGFloat, in context: CGContext) {
        let safeZoom = max(zoom, 0.25)
        let color: NSColor = preview.targetNodeID != nil ? .systemGreen : nsColor(for: preview.kind)

        context.saveGState()
        defer { context.restoreGState() }

        context.setStrokeColor(color.cgColor)
        context.setLineWidth(max(preview.kind.lineWidth, 1.5 / safeZoom))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let dash = preview.kind.dashPattern()
        if !dash.isEmpty {
            context.setLineDash(phase: 0, lengths: dash)
        } else {
            context.setLineDash(phase: 0, lengths: [6 / safeZoom, 4 / safeZoom])
        }

        context.move(to: preview.startWorldPoint)
        context.addLine(to: preview.endWorldPoint)
        context.strokePath()

        if hypot(preview.endWorldPoint.x - preview.startWorldPoint.x, preview.endWorldPoint.y - preview.startWorldPoint.y) >= 8 {
            context.setLineDash(phase: 0, lengths: [])
            drawArrowhead(
                style: .filled,
                from: preview.startWorldPoint,
                to: preview.endWorldPoint,
                color: color,
                lineWidth: max(preview.kind.lineWidth, 1.5 / safeZoom),
                in: context
            )
        }
    }

    private static func drawDropTemplatePreview(_ preview: DropTemplatePreview, overlay: BoardRenderOverlayState, in context: CGContext) {
        let safeZoom = max(overlay.viewportZoom, 0.25)
        let ghostNode = DiagramNode(
            title: preview.template.title,
            subtitle: preview.template.subtitle,
            symbolName: preview.template.symbolName,
            x: Double(preview.worldOrigin.x),
            y: Double(preview.worldOrigin.y),
            width: preview.template.defaultWidth,
            height: preview.template.defaultHeight,
            tint: preview.template.tint,
            category: preview.template.category,
            shape: preview.template.shape,
            fillStyle: preview.template.fillStyle,
            borderStyle: .dashed
        )
        let rect = CGRect(x: ghostNode.x, y: ghostNode.y, width: ghostNode.width, height: ghostNode.height)

        context.saveGState()
        context.setAlpha(0.72)

        let path = bezierPath(for: ghostNode.shape, in: rect)
        (nodeFillColor(for: ghostNode) ?? NSColor.windowBackgroundColor).setFill()
        path.fill()

        let dash: [CGFloat] = [6 / safeZoom, 4 / safeZoom]
        path.setLineDash(dash, count: dash.count, phase: 0)
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1.8 / safeZoom
        path.stroke()

        drawNodeContent(ghostNode, in: rect, symbolRenderScale: overlay.symbolRenderScale)
        context.restoreGState()
    }

    private static func drawManualRouteHandles(_ manualRoute: ManualConnectorRoute, zoom: CGFloat) {
        let safeZoom = max(zoom, 0.25)
        let size = max(10, 8 / safeZoom)

        for waypoint in manualRoute.waypoints {
            let center = waypoint.point
            let rect = CGRect(
                x: center.x - size / 2,
                y: center.y - size / 2,
                width: size,
                height: size
            )
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            NSColor.controlAccentColor.setFill()
            path.fill()
            NSColor.textBackgroundColor.setStroke()
            path.lineWidth = max(1.5 / safeZoom, 1)
            path.stroke()
        }
    }

    static func drawSymbol(
        _ name: String,
        tint: NSColor,
        in rect: CGRect,
        pointSize: CGFloat,
        renderScale: CGFloat = 2
    ) {
        guard let image = SymbolCatalog.image(named: name) else {
            drawText("?", in: rect, font: .systemFont(ofSize: pointSize, weight: .bold), color: tint, alignment: .center)
            return
        }

        let effectiveScale = min(max(renderScale, 1), 4)
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize * effectiveScale, weight: .semibold)
        let configuredImage = image.withSymbolConfiguration(configuration) ?? image

        guard let context = NSGraphicsContext.current?.cgContext,
              let cgImage = configuredImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            tint.set()
            configuredImage.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return
        }

        let aspect = CGFloat(cgImage.width) / max(CGFloat(cgImage.height), 1)
        let drawRect: CGRect
        if aspect >= 1 {
            let fittedHeight = rect.width / aspect
            drawRect = CGRect(x: rect.minX, y: rect.midY - fittedHeight / 2, width: rect.width, height: fittedHeight)
        } else {
            let fittedWidth = rect.height * aspect
            drawRect = CGRect(x: rect.midX - fittedWidth / 2, y: rect.minY, width: fittedWidth, height: rect.height)
        }

        context.saveGState()
        context.clip(to: drawRect, mask: cgImage)
        context.setFillColor(tint.cgColor)
        context.fill(drawRect)
        context.restoreGState()
    }

    private static func drawText(
        _ text: String,
        in rect: CGRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left
    ) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byTruncatingTail
        paragraphStyle.alignment = alignment
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle
        ]
        text.draw(in: rect, withAttributes: attributes)
    }

    private static func drawMultilineText(_ text: String, in rect: CGRect, font: NSFont, color: NSColor) {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.alignment = .left
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle
        ]

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        text.draw(in: rect, withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }
}
