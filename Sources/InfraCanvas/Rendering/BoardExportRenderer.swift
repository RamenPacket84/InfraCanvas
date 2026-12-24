import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

enum BoardExportFormat: String, CaseIterable, Identifiable {
    case png
    case pdf
    case svg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .png: "PNG"
        case .pdf: "PDF"
        case .svg: "SVG"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .pdf: "pdf"
        case .svg: "svg"
        }
    }

    var contentType: UTType {
        switch self {
        case .png: .png
        case .pdf: .pdf
        case .svg: .svg
        }
    }
}

enum BoardExportAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system:
            nil
        case .light:
            NSAppearance(named: .aqua)
        case .dark:
            NSAppearance(named: .darkAqua)
        }
    }
}

enum BoardExportBackgroundMode: String, CaseIterable, Identifiable {
    case boardDefault
    case solid
    case grid
    case transparent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .boardDefault: "Match Board"
        case .solid: "Solid"
        case .grid: "Grid"
        case .transparent: "Transparent"
        }
    }
}

struct BoardExportOptions: Equatable {
    var appearance: BoardExportAppearance = .system
    var backgroundMode: BoardExportBackgroundMode = .boardDefault
    var scale: CGFloat = 2
    var padding: CGFloat = 72
    var selectionOnly: Bool = false

    func shouldFillBackground() -> Bool {
        backgroundMode != .transparent
    }

    func shouldDrawGrid(for board: Board) -> Bool {
        switch backgroundMode {
        case .boardDefault:
            board.backgroundStyle == .grid
        case .grid:
            true
        case .solid, .transparent:
            false
        }
    }
}

enum BoardExportError: LocalizedError {
    case invalidPNGDimensions
    case couldNotCreateImage
    case couldNotEncodePNG
    case couldNotCreatePDF
    case couldNotEncodeSVG

    var errorDescription: String? {
        switch self {
        case .invalidPNGDimensions:
            "This diagram cannot be rendered at the requested PNG size. Lower the resolution, export a smaller selection, or use PDF or SVG."
        case .couldNotCreateImage:
            "InfraCanvas could not create the export image."
        case .couldNotEncodePNG:
            "InfraCanvas could not encode the PNG export."
        case .couldNotCreatePDF:
            "InfraCanvas could not create the PDF export."
        case .couldNotEncodeSVG:
            "InfraCanvas could not encode the SVG export."
        }
    }
}

/// Limit the uncompressed RGBA surface. Encoding and clipboard conversions need additional memory.
struct PNGDimensions {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let scale: CGFloat

    init(size: CGSize, scale: CGFloat) throws {
        let effectiveScale = min(max(scale, 1), 4)
        guard scale.isFinite, scale > 0,
              let width = Int(exactly: ceil(size.width * effectiveScale)),
              let height = Int(exactly: ceil(size.height * effectiveScale)),
              (1...32_768).contains(width), (1...32_768).contains(height) else {
            throw BoardExportError.invalidPNGDimensions
        }
        // Both dimensions are bounded before multiplying, even on extreme world coordinates.
        let row = width * 4
        guard height <= (256 * 1024 * 1024) / row else {
            throw BoardExportError.invalidPNGDimensions
        }
        self.width = width
        self.height = height
        self.bytesPerRow = row
        self.scale = effectiveScale
    }
}

struct BoardExportRenderer {
    var board: Board
    var options: BoardExportOptions
    let routes: [DiagramEdge.ID: ConnectorRoute]

    var padding: CGFloat {
        get { options.padding }
        set { options.padding = newValue }
    }

    var scale: CGFloat {
        get { options.scale }
        set { options.scale = newValue }
    }

    init(board: Board, padding: CGFloat, scale: CGFloat = 2) {
        self.init(
            board: board,
            options: BoardExportOptions(scale: scale, padding: padding)
        )
    }

    init(
        board: Board,
        options: BoardExportOptions = BoardExportOptions(),
        routes: [DiagramEdge.ID: ConnectorRoute]? = nil
    ) {
        self.board = board
        self.options = options
        self.routes = routes ?? BoardRouteCache.computeRoutes(for: board)
    }

    var contentBounds: CGRect {
        let visibleNodes = board.nodes.filter { !$0.isHidden }
        guard var bounds = visibleNodes.first?.exportWorldRect else {
            return CGRect(x: 0, y: 0, width: 960, height: 640)
        }

        for node in visibleNodes.dropFirst() {
            bounds = bounds.union(node.exportWorldRect)
        }

        for group in board.groups where group.showsFrame {
            if let groupRect = BoardRenderer.groupFrameRect(for: group, in: board) {
                bounds = bounds.union(groupRect.insetBy(dx: 0, dy: -16))
            }
        }

        let obstacleRects = visibleNodes
            .filter { !$0.shape.isBackgroundContainer }
            .map(\.exportWorldRect)

        for edge in board.edges {
            if let route = routes[edge.id] {
                for point in route.points {
                    bounds = bounds.union(CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20))
                }
                if let labelRect = BoardRenderer.connectorLabelRect(for: edge, route: route, obstacleRects: obstacleRects) {
                    bounds = bounds.union(labelRect)
                }
            }

            if let manualRoute = edge.manualRoute {
                for waypoint in manualRoute.waypoints {
                    bounds = bounds.union(CGRect(x: waypoint.x, y: waypoint.y, width: 1, height: 1))
                }
            }
        }

        return bounds
    }

    var exportSize: CGSize {
        let bounds = contentBounds
        return CGSize(
            width: max(bounds.width + options.padding * 2, 320),
            height: max(bounds.height + options.padding * 2, 240)
        )
    }

    func pngData() throws -> Data {
        guard options.padding.isFinite, options.padding >= 0 else { throw BoardExportError.invalidPNGDimensions }
        let size = exportSize
        let pixels = try PNGDimensions(size: size, scale: options.scale)

        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels.width,
            pixelsHigh: pixels.height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixels.bytesPerRow,
            bitsPerPixel: 0
        ) else {
            throw BoardExportError.couldNotCreateImage
        }

        representation.size = size

        guard let graphicsContext = NSGraphicsContext(bitmapImageRep: representation) else {
            throw BoardExportError.couldNotCreateImage
        }

        performWithAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            graphicsContext.cgContext.scaleBy(x: pixels.scale, y: pixels.scale)
            draw(in: CGRect(origin: .zero, size: size), symbolRenderScale: pixels.scale)
            NSGraphicsContext.restoreGraphicsState()
        }

        guard let data = representation.representation(using: .png, properties: [:]) else {
            throw BoardExportError.couldNotEncodePNG
        }

        return data
    }

    func writePNG(to url: URL) throws {
        let data = try pngData()
        try data.write(to: url, options: .atomic)
    }

    func pdfData() throws -> Data {
        let size = exportSize
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)

        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw BoardExportError.couldNotCreatePDF
        }

        performWithAppearance {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            draw(in: mediaBox, symbolRenderScale: 3)
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
            context.closePDF()
        }

        return data as Data
    }

    func writePDF(to url: URL) throws {
        let data = try pdfData()
        try data.write(to: url, options: .atomic)
    }

    func svgString() -> String {
        var result = ""
        performWithAppearance {
            result = buildSVGString()
        }
        return result
    }

    func svgData() throws -> Data {
        guard let data = svgString().data(using: .utf8) else {
            throw BoardExportError.couldNotEncodeSVG
        }
        return data
    }

    func writeSVG(to url: URL) throws {
        let data = try svgData()
        try data.write(to: url, options: .atomic)
    }

    private func performWithAppearance(_ work: () -> Void) {
        if let appearance = options.appearance.nsAppearance {
            appearance.performAsCurrentDrawingAppearance(work)
        } else {
            work()
        }
    }

    private func draw(in rect: CGRect, symbolRenderScale: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        if options.shouldFillBackground() {
            NSColor.textBackgroundColor.setFill()
            rect.fill()
        } else {
            context.clear(rect)
        }

        context.saveGState()
        defer { context.restoreGState() }

        let bounds = contentBounds
        let offset = CGSize(width: options.padding - bounds.minX, height: options.padding - bounds.minY)
        context.translateBy(x: offset.width, y: offset.height)

        if options.shouldDrawGrid(for: board) {
            let visibleWorldRect = CGRect(
                x: -offset.width,
                y: -offset.height,
                width: rect.width,
                height: rect.height
            )
            BoardRenderer.drawWorldGrid(in: visibleWorldRect, alpha: 0.30, lineWidth: 1, in: context)
        }

        let overlay = BoardRenderOverlayState(
            viewportZoom: 1,
            symbolRenderScale: symbolRenderScale
        )
        BoardRenderer.drawBoard(board, routes: routes, overlay: overlay, in: context)
    }

    private func buildSVGString() -> String {
        let size = exportSize
        let bounds = contentBounds
        let offset = CGSize(width: options.padding - bounds.minX, height: options.padding - bounds.minY)

        func svgX(_ worldX: CGFloat) -> CGFloat {
            worldX + offset.width
        }

        func svgY(_ worldY: CGFloat) -> CGFloat {
            size.height - (worldY + offset.height)
        }

        func svgRect(_ worldRect: CGRect) -> CGRect {
            CGRect(
                x: svgX(worldRect.minX),
                y: size.height - (worldRect.maxY + offset.height),
                width: worldRect.width,
                height: worldRect.height
            )
        }

        let backgroundFill = svgColor(NSColor.textBackgroundColor)
        let borderStroke = svgColor(NSColor.separatorColor, alphaMultiplier: 0.45)
        let gridDotFill = svgColor(NSColor.secondaryLabelColor, alphaMultiplier: 0.28)
        let labelColor = svgColor(NSColor.labelColor)
        let secondaryLabelColor = svgColor(NSColor.secondaryLabelColor)
        let labelBgFill = svgColor(NSColor.textBackgroundColor, alphaMultiplier: 0.94)

        var lines: [String] = []
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(fmt(size.width))\" height=\"\(fmt(size.height))\" viewBox=\"0 0 \(fmt(size.width)) \(fmt(size.height))\">"
        )
        lines.append("  <title>\(xmlEscaped(board.name))</title>")
        lines.append("  <defs>")
        lines.append("    <style>")
        lines.append("      .ic-title { font-family: -apple-system, BlinkMacSystemFont, \"Segoe UI\", Roboto, Helvetica, Arial, sans-serif; font-size: 14px; font-weight: 600; fill: \(labelColor); }")
        lines.append("      .ic-subtitle { font-family: -apple-system, BlinkMacSystemFont, \"Segoe UI\", Roboto, Helvetica, Arial, sans-serif; font-size: 11px; font-weight: 400; fill: \(secondaryLabelColor); }")
        lines.append("      .ic-notes { font-family: -apple-system, BlinkMacSystemFont, \"Segoe UI\", Roboto, Helvetica, Arial, sans-serif; font-size: 11px; font-weight: 400; fill: \(secondaryLabelColor); }")
        lines.append("      .ic-edge-label { font-family: -apple-system, BlinkMacSystemFont, \"Segoe UI\", Roboto, Helvetica, Arial, sans-serif; font-size: 11px; font-weight: 500; fill: \(secondaryLabelColor); text-anchor: middle; }")
        lines.append("    </style>")
        lines.append("  </defs>")

        if options.shouldFillBackground() {
            lines.append("  <rect x=\"0\" y=\"0\" width=\"\(fmt(size.width))\" height=\"\(fmt(size.height))\" fill=\"\(backgroundFill)\" />")
        }

        if options.shouldDrawGrid(for: board) {
            let spacing = BoardRenderer.gridSpacing
            let modX = offset.width.truncatingRemainder(dividingBy: spacing)
            let phaseX = modX >= 0 ? modX : modX + spacing
            let rawPhaseY = (size.height - offset.height).truncatingRemainder(dividingBy: spacing)
            let phaseY = rawPhaseY >= 0 ? rawPhaseY : rawPhaseY + spacing
            lines.append("  <defs>")
            lines.append("    <pattern id=\"ic-dot-grid\" x=\"\(fmt(phaseX))\" y=\"\(fmt(phaseY))\" width=\"\(fmt(spacing))\" height=\"\(fmt(spacing))\" patternUnits=\"userSpaceOnUse\">")
            lines.append("      <circle cx=\"0\" cy=\"0\" r=\"1.1\" fill=\"\(gridDotFill)\" />")
            lines.append("      <circle cx=\"\(fmt(spacing))\" cy=\"0\" r=\"1.1\" fill=\"\(gridDotFill)\" />")
            lines.append("      <circle cx=\"0\" cy=\"\(fmt(spacing))\" r=\"1.1\" fill=\"\(gridDotFill)\" />")
            lines.append("      <circle cx=\"\(fmt(spacing))\" cy=\"\(fmt(spacing))\" r=\"1.1\" fill=\"\(gridDotFill)\" />")
            lines.append("    </pattern>")
            lines.append("  </defs>")
            lines.append("  <rect x=\"0\" y=\"0\" width=\"\(fmt(size.width))\" height=\"\(fmt(size.height))\" fill=\"url(#ic-dot-grid)\" />")
        }

        func appendNodeSVG(_ node: DiagramNode, suffix: String) {
            let worldRect = node.exportWorldRect
            let rect = svgRect(worldRect)
            let clipID = "clip-\(node.id.uuidString)-\(suffix)"
            let fillColor = BoardRenderer.nodeFillColor(for: node).map { svgColor($0) } ?? "none"
            let strokeColor = BoardRenderer.nodeStrokeColor(for: node).map { svgColor($0) } ?? "none"
            let strokeWidth = node.borderStyle == .none ? "0" : (node.shape == .container ? "1.25" : "1")
            let dashAttr = node.borderStyle == .dashed ? #" stroke-dasharray="6 4""# : ""
            let isSolidForeground = node.fillStyle == .solid && !node.shape.isBackgroundContainer
            let titleFill = isSolidForeground ? "#FFFFFF" : labelColor
            let subtitleFill = isSolidForeground ? "rgba(255,255,255,0.84)" : secondaryLabelColor
            let iconTint: NSColor = isSolidForeground ? .white : BoardRenderer.nsColor(for: node.tint)

            lines.append("  <g>")

            if node.shape != .text {
                switch node.shape {
                case .roundedCard, .container:
                    lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"\(fmt(rect.height))\" rx=\"10\" ry=\"10\" fill=\"\(fillColor)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\"\(dashAttr) />")
                case .rectangle:
                    lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"\(fmt(rect.height))\" rx=\"3\" ry=\"3\" fill=\"\(fillColor)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\"\(dashAttr) />")
                case .pill:
                    let r = min(rect.width, rect.height) / 2
                    lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"\(fmt(rect.height))\" rx=\"\(fmt(r))\" ry=\"\(fmt(r))\" fill=\"\(fillColor)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\"\(dashAttr) />")
                case .diamond:
                    let pts = "\(fmt(rect.midX)),\(fmt(rect.minY)) \(fmt(rect.maxX)),\(fmt(rect.midY)) \(fmt(rect.midX)),\(fmt(rect.maxY)) \(fmt(rect.minX)),\(fmt(rect.midY))"
                    lines.append("    <polygon points=\"\(pts)\" fill=\"\(fillColor)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\"\(dashAttr) />")
                case .cylinder:
                    let capH = min(max(rect.height * 0.16, 14), 24)
                    let ry = capH / 2
                    let rx = rect.width / 2
                    let topY = rect.minY + ry
                    let botY = rect.maxY - ry
                    let d = "M \(fmt(rect.minX)) \(fmt(topY)) A \(fmt(rx)) \(fmt(ry)) 0 0 1 \(fmt(rect.maxX)) \(fmt(topY)) L \(fmt(rect.maxX)) \(fmt(botY)) A \(fmt(rx)) \(fmt(ry)) 0 0 1 \(fmt(rect.minX)) \(fmt(botY)) Z"
                    lines.append("    <path d=\"\(d)\" fill=\"\(fillColor)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\"\(dashAttr) />")
                    let capFill = svgColor(BoardRenderer.nsColor(for: node.tint), alphaMultiplier: isSolidForeground ? 0.25 : 0.12)
                    lines.append("    <ellipse cx=\"\(fmt(rect.midX))\" cy=\"\(fmt(topY))\" rx=\"\(fmt(rx))\" ry=\"\(fmt(ry))\" fill=\"\(capFill)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\" />")
                case .callout:
                    let fold: CGFloat = 16
                    let d = "M \(fmt(rect.minX)) \(fmt(rect.minY)) L \(fmt(rect.maxX - fold)) \(fmt(rect.minY)) L \(fmt(rect.maxX)) \(fmt(rect.minY + fold)) L \(fmt(rect.maxX)) \(fmt(rect.maxY)) L \(fmt(rect.minX)) \(fmt(rect.maxY)) Z"
                    lines.append("    <path d=\"\(d)\" fill=\"\(fillColor)\" stroke=\"\(strokeColor)\" stroke-width=\"\(strokeWidth)\"\(dashAttr) />")
                    let foldPts = "\(fmt(rect.maxX - fold)),\(fmt(rect.minY)) \(fmt(rect.maxX - fold)),\(fmt(rect.minY + fold)) \(fmt(rect.maxX)),\(fmt(rect.minY + fold))"
                    let foldFill = svgColor(BoardRenderer.nsColor(for: node.tint), alphaMultiplier: 0.22)
                    lines.append("    <polygon points=\"\(foldPts)\" fill=\"\(foldFill)\" stroke=\"\(strokeColor)\" stroke-width=\"1\" />")
                case .text:
                    break
                }

                if node.fillStyle == .accentBar, node.shape == .roundedCard || node.shape == .rectangle {
                    let barColor = svgColor(BoardRenderer.nsColor(for: node.tint))
                    lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY + 2))\" width=\"4.5\" height=\"\(fmt(max(rect.height - 4, 4)))\" rx=\"2\" fill=\"\(barColor)\" />")
                }

                if node.shape == .container {
                    let headerBg = svgColor(BoardRenderer.nsColor(for: node.tint), alphaMultiplier: 0.15)
                    lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"34\" rx=\"10\" ry=\"10\" fill=\"\(headerBg)\" />")
                }
            }

            if node.shape != .text && node.shape != .diamond {
                let iconWorldRect: CGRect
                if node.shape == .container {
                    iconWorldRect = CGRect(x: worldRect.minX + 12, y: worldRect.maxY - 27, width: 20, height: 20)
                } else if node.shape == .cylinder {
                    let capH = min(max(worldRect.height * 0.16, 14), 24)
                    let bodyMidY = worldRect.minY + (worldRect.height - capH) / 2
                    iconWorldRect = CGRect(x: worldRect.minX + 14, y: bodyMidY - 18, width: 36, height: 36)
                } else {
                    let expanded = worldRect.height > 120
                    let iconX = worldRect.minX + (node.fillStyle == .accentBar ? 16 : 14)
                    iconWorldRect = expanded
                        ? CGRect(x: iconX, y: worldRect.maxY - 56, width: 40, height: 40)
                        : CGRect(x: iconX, y: worldRect.midY - 20, width: 40, height: 40)
                }
                let iconSVGRect = svgRect(iconWorldRect)
                if let iconDataURI = symbolPNGDataURI(name: node.symbolName, tint: iconTint) {
                    lines.append("    <image x=\"\(fmt(iconSVGRect.minX))\" y=\"\(fmt(iconSVGRect.minY))\" width=\"\(fmt(iconSVGRect.width))\" height=\"\(fmt(iconSVGRect.height))\" href=\"\(iconDataURI)\" preserveAspectRatio=\"xMidYMid meet\" />")
                }
            }

            let titleSVGRect = svgRect(BoardRenderer.nodeTitleRect(in: worldRect, shape: node.shape))
            let subtitleSVGRect = svgRect(BoardRenderer.nodeSubtitleRect(in: worldRect, shape: node.shape))
            let isCentered = node.shape == .diamond
            let anchorAttr = isCentered ? #" text-anchor="middle""# : ""
            let textAnchorX = isCentered ? titleSVGRect.midX : titleSVGRect.minX

            lines.append("    <clipPath id=\"\(clipID)\"><rect x=\"\(fmt(rect.minX + 8))\" y=\"\(fmt(rect.minY + 6))\" width=\"\(fmt(max(rect.width - 16, 10)))\" height=\"\(fmt(max(rect.height - 12, 10)))\" /></clipPath>")
            lines.append("    <g clip-path=\"url(#\(clipID))\">")
            let titleFontSize = node.shape == .text ? "16px" : (node.shape == .container ? "13px" : "14px")
            lines.append("      <text x=\"\(fmt(textAnchorX))\" y=\"\(fmt(titleSVGRect.minY + 15))\" class=\"ic-title\" style=\"fill: \(titleFill); font-size: \(titleFontSize);\"\(anchorAttr)>\(xmlEscaped(node.title))</text>")
            if !node.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("      <text x=\"\(fmt(textAnchorX))\" y=\"\(fmt(subtitleSVGRect.minY + 13))\" class=\"ic-subtitle\" style=\"fill: \(subtitleFill);\"\(anchorAttr)>\(xmlEscaped(node.subtitle))</text>")
            }

            let trimmedNotes = node.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if (node.shape == .roundedCard || node.shape == .rectangle || node.shape == .pill || node.shape == .callout),
               worldRect.height > 120,
               !trimmedNotes.isEmpty {
                let notesFont = NSFont.systemFont(ofSize: 11, weight: .regular)
                let noteLines = BoardRenderer.wrappedLines(for: trimmedNotes, maxWidth: max(rect.width - 28, 10), font: notesFont)
                let noteStartY = rect.minY + 74
                for (index, line) in noteLines.enumerated() {
                    let y = noteStartY + CGFloat(index) * 14
                    if y > rect.maxY - 10 { break }
                    lines.append("      <text x=\"\(fmt(rect.minX + 14))\" y=\"\(fmt(y))\" class=\"ic-notes\" style=\"fill: \(subtitleFill);\">\(xmlEscaped(line))</text>")
                }
            }
            lines.append("    </g>")
            lines.append("  </g>")
        }

        // Layer 1: Persistent group frames & background container nodes.
        for group in board.groups where group.showsFrame {
            guard let frameWorldRect = BoardRenderer.groupFrameRect(for: group, in: board) else { continue }
            let rect = svgRect(frameWorldRect)
            let tint = BoardRenderer.nsColor(for: group.tint)
            let groupFill = svgColor(tint, alphaMultiplier: 0.06)
            let groupStroke = svgColor(tint, alphaMultiplier: 0.42)
            let groupText = svgColor(tint)
            lines.append("  <g>")
            lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"\(fmt(rect.height))\" rx=\"14\" ry=\"14\" fill=\"\(groupFill)\" stroke=\"\(groupStroke)\" stroke-width=\"1.2\" stroke-dasharray=\"6 4\" />")
            let badgeW = max(CGFloat(group.name.count) * 7 + 18, 48)
            lines.append("    <rect x=\"\(fmt(rect.minX + 12))\" y=\"\(fmt(rect.minY - 11))\" width=\"\(fmt(badgeW))\" height=\"22\" rx=\"6\" ry=\"6\" fill=\"\(labelBgFill)\" stroke=\"\(groupStroke)\" stroke-width=\"1\" />")
            lines.append("    <text x=\"\(fmt(rect.minX + 20))\" y=\"\(fmt(rect.minY + 4))\" class=\"ic-subtitle\" style=\"fill: \(groupText); font-weight: 600;\">\(xmlEscaped(group.name))</text>")
            lines.append("  </g>")
        }

        let visibleNodes = board.nodes.filter { !$0.isHidden }

        for node in visibleNodes where node.shape.isBackgroundContainer {
            appendNodeSVG(node, suffix: "bg")
        }

        func appendArrowSVG(style: ConnectorArrowStyle, from start: CGPoint, to end: CGPoint, stroke: String, lineWidth: CGFloat) {
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length: CGFloat = 10
            let spread = CGFloat.pi / 7
            switch style {
            case .none:
                return
            case .filled:
                let first = CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread))
                let second = CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread))
                lines.append("    <polygon points=\"\(fmt(end.x)),\(fmt(end.y)) \(fmt(first.x)),\(fmt(first.y)) \(fmt(second.x)),\(fmt(second.y))\" fill=\"\(stroke)\" />")
            case .open:
                let first = CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread))
                let second = CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread))
                lines.append("    <polyline points=\"\(fmt(first.x)),\(fmt(first.y)) \(fmt(end.x)),\(fmt(end.y)) \(fmt(second.x)),\(fmt(second.y))\" fill=\"none\" stroke=\"\(stroke)\" stroke-width=\"\(fmt(lineWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\" />")
            case .diamond:
                let halfLen: CGFloat = 6.5
                let halfW: CGFloat = 4.5
                let mid = CGPoint(x: end.x - halfLen * cos(angle), y: end.y - halfLen * sin(angle))
                let back = CGPoint(x: end.x - halfLen * 2 * cos(angle), y: end.y - halfLen * 2 * sin(angle))
                let left = CGPoint(x: mid.x - halfW * sin(angle), y: mid.y + halfW * cos(angle))
                let right = CGPoint(x: mid.x + halfW * sin(angle), y: mid.y - halfW * cos(angle))
                lines.append("    <polygon points=\"\(fmt(end.x)),\(fmt(end.y)) \(fmt(left.x)),\(fmt(left.y)) \(fmt(back.x)),\(fmt(back.y)) \(fmt(right.x)),\(fmt(right.y))\" fill=\"\(stroke)\" />")
            case .circle:
                let radius: CGFloat = 4
                let center = CGPoint(x: end.x - radius * cos(angle), y: end.y - radius * sin(angle))
                lines.append("    <circle cx=\"\(fmt(center.x))\" cy=\"\(fmt(center.y))\" r=\"\(fmt(radius))\" fill=\"\(stroke)\" />")
            }
        }

        // Layer 2: Connectors.
        let obstacleRects = visibleNodes
            .filter { !$0.shape.isBackgroundContainer }
            .map(\.exportWorldRect)
        var priorVerticalSegments: [ConnectorSegment] = []

        for edge in board.edges {
            guard let route = routes[edge.id], route.points.count >= 2 else { continue }
            let stroke = svgColor(BoardRenderer.nsColor(for: edge.kind))
            let dashPattern = edge.kind.dashPattern()
            let dashAttr = dashPattern.isEmpty ? "" : " stroke-dasharray=\"\(dashPattern.map(fmt).joined(separator: " "))\""

            lines.append("  <g>")
            if let curve = route.cubicCurve {
                let d = "M \(fmt(svgX(curve.start.x))) \(fmt(svgY(curve.start.y))) C \(fmt(svgX(curve.control1.x))) \(fmt(svgY(curve.control1.y))), \(fmt(svgX(curve.control2.x))) \(fmt(svgY(curve.control2.y))), \(fmt(svgX(curve.end.x))) \(fmt(svgY(curve.end.y)))"
                lines.append("    <path d=\"\(d)\" fill=\"none\" stroke=\"\(stroke)\" stroke-width=\"\(fmt(edge.kind.lineWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(dashAttr) />")
            } else if edge.style == .orthogonal {
                let pathData = svgOrthogonalPathData(
                    points: route.points,
                    priorVerticalSegments: board.lineJumpsEnabled ? priorVerticalSegments : [],
                    svgX: svgX,
                    svgY: svgY
                )
                lines.append("    <path d=\"\(pathData)\" fill=\"none\" stroke=\"\(stroke)\" stroke-width=\"\(fmt(edge.kind.lineWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(dashAttr) />")
                if board.lineJumpsEnabled {
                    priorVerticalSegments.append(contentsOf: route.segments.filter { $0.axis == .vertical })
                }
            } else {
                let pointsAttr = route.points.map { "\(fmt(svgX($0.x))),\(fmt(svgY($0.y)))" }.joined(separator: " ")
                lines.append("    <polyline points=\"\(pointsAttr)\" fill=\"none\" stroke=\"\(stroke)\" stroke-width=\"\(fmt(edge.kind.lineWidth))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(dashAttr) />")
            }

            if edge.endArrow != .none {
                appendArrowSVG(
                    style: edge.endArrow,
                    from: CGPoint(x: svgX(route.arrowStart.x), y: svgY(route.arrowStart.y)),
                    to: CGPoint(x: svgX(route.end.x), y: svgY(route.end.y)),
                    stroke: stroke,
                    lineWidth: edge.kind.lineWidth
                )
            }

            if edge.startArrow != .none {
                appendArrowSVG(
                    style: edge.startArrow,
                    from: CGPoint(x: svgX(route.startArrowFrom.x), y: svgY(route.startArrowFrom.y)),
                    to: CGPoint(x: svgX(route.start.x), y: svgY(route.start.y)),
                    stroke: stroke,
                    lineWidth: edge.kind.lineWidth
                )
            }

            let trimmedLabel = edge.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if edge.showsLabel,
               !trimmedLabel.isEmpty,
               let labelWorldRect = BoardRenderer.connectorLabelRect(for: edge, route: route, obstacleRects: obstacleRects) {
                let rect = svgRect(labelWorldRect)
                lines.append("    <rect x=\"\(fmt(rect.minX))\" y=\"\(fmt(rect.minY))\" width=\"\(fmt(rect.width))\" height=\"\(fmt(rect.height))\" rx=\"7\" ry=\"7\" fill=\"\(labelBgFill)\" stroke=\"\(borderStroke)\" stroke-width=\"1\" />")

                let labelFont = NSFont.systemFont(ofSize: BoardRenderer.labelFontSize, weight: .medium)
                let wrapped = BoardRenderer.wrappedLines(
                    for: trimmedLabel,
                    maxWidth: BoardRenderer.labelMaxTextWidth,
                    font: labelFont,
                    maxLines: 3
                )
                let lineHeight: CGFloat = 14
                let totalTextHeight = CGFloat(wrapped.count) * lineHeight
                let firstBaseline = rect.midY - totalTextHeight / 2 + 11
                for (index, textLine) in wrapped.enumerated() {
                    let y = firstBaseline + CGFloat(index) * lineHeight
                    lines.append("    <text x=\"\(fmt(rect.midX))\" y=\"\(fmt(y))\" class=\"ic-edge-label\">\(xmlEscaped(textLine))</text>")
                }
            }
            lines.append("  </g>")
        }

        // Layer 3: Foreground nodes.
        for node in visibleNodes where !node.shape.isBackgroundContainer {
            appendNodeSVG(node, suffix: "fg")
        }

        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    private func svgOrthogonalPathData(
        points: [CGPoint],
        priorVerticalSegments: [ConnectorSegment],
        svgX: (CGFloat) -> CGFloat,
        svgY: (CGFloat) -> CGFloat
    ) -> String {
        guard points.count >= 2 else { return "" }
        var commands: [String] = ["M \(fmt(svgX(points[0].x))) \(fmt(svgY(points[0].y)))"]

        for index in 0..<(points.count - 1) {
            let start = points[index]
            let end = points[index + 1]
            let isFirst = index == 0
            let isLast = index == points.count - 2

            let segLen = hypot(end.x - start.x, end.y - start.y)
            let startTrim: CGFloat = isFirst ? 0 : min(BoardRenderer.elbowCornerRadius, segLen * 0.45)
            let endTrim: CGFloat = isLast ? 0 : min(BoardRenderer.elbowCornerRadius, segLen * 0.45)

            let dx = end.x - start.x
            let dy = end.y - start.y
            let ux = segLen > 0 ? dx / segLen : 0
            let uy = segLen > 0 ? dy / segLen : 0

            let trimmedStart = CGPoint(x: start.x + ux * startTrim, y: start.y + uy * startTrim)
            let trimmedEnd = CGPoint(x: end.x - ux * endTrim, y: end.y - uy * endTrim)

            if !isFirst {
                commands.append("Q \(fmt(svgX(start.x))) \(fmt(svgY(start.y))) \(fmt(svgX(trimmedStart.x))) \(fmt(svgY(trimmedStart.y)))")
            }

            let segment = ConnectorSegment(start: start, end: end)
            if segment.axis == .horizontal, !priorVerticalSegments.isEmpty {
                let r = BoardRenderer.lineJumpRadius
                let crossingXs = ConnectorCrossingDetector.horizontalCrossingXs(
                    for: segment,
                    against: priorVerticalSegments,
                    endClearance: max(12, max(startTrim, endTrim) + r + 2)
                )
                if !crossingXs.isEmpty {
                    let orderedXs = dx >= 0 ? crossingXs : crossingXs.reversed()
                    for crossX in orderedXs {
                        let beforeX = crossX + (dx >= 0 ? -r : r)
                        let afterX = crossX + (dx >= 0 ? r : -r)
                        let sweep = dx >= 0 ? 1 : 0
                        commands.append("L \(fmt(svgX(beforeX))) \(fmt(svgY(start.y)))")
                        commands.append("A \(fmt(r)) \(fmt(r)) 0 0 \(sweep) \(fmt(svgX(afterX))) \(fmt(svgY(start.y)))")
                    }
                }
            }

            commands.append("L \(fmt(svgX(trimmedEnd.x))) \(fmt(svgY(trimmedEnd.y)))")
        }

        return commands.joined(separator: " ")
    }

    private func symbolPNGDataURI(name: String, tint: NSColor) -> String? {
        let size = CGSize(width: 40, height: 40)
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }

        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        graphicsContext.cgContext.scaleBy(x: scale, y: scale)
        graphicsContext.cgContext.clear(CGRect(origin: .zero, size: size))
        BoardRenderer.drawSymbol(name, tint: tint, in: CGRect(origin: .zero, size: size), pointSize: 24, renderScale: scale)
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        return "data:image/png;base64,\(pngData.base64EncodedString())"
    }

    private func svgColor(_ color: NSColor, alphaMultiplier: CGFloat = 1) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else {
            return "#888888"
        }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        let a = min(max(rgb.alphaComponent * alphaMultiplier, 0), 1)
        if a >= 0.999 {
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        return String(format: "rgba(%d,%d,%d,%.3f)", r, g, b, a)
    }

    private func fmt(_ value: CGFloat) -> String {
        let rounded = (value * 100).rounded() / 100
        if abs(rounded.truncatingRemainder(dividingBy: 1)) < 0.001 {
            return String(Int(rounded))
        }
        return String(format: "%.2f", rounded)
    }

    private func xmlEscaped(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

@MainActor
final class ExportOptionsAccessoryController {
    var options: BoardExportOptions
    let view: NSView

    private let appearancePopup = NSPopUpButton()
    private let backgroundPopup = NSPopUpButton()
    private let scalePopup = NSPopUpButton()
    private let selectionCheckbox = NSButton(checkboxWithTitle: "Export selected components only", target: nil, action: nil)

    init(format: BoardExportFormat, hasSelection: Bool, initialOptions: BoardExportOptions = BoardExportOptions()) {
        self.options = initialOptions

        let container = NSView(frame: CGRect(x: 0, y: 0, width: 340, height: hasSelection ? 132 : 104))
        self.view = container

        let grid = NSGridView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.xPlacement = .leading
        grid.yPlacement = .center

        for appearance in BoardExportAppearance.allCases {
            appearancePopup.addItem(withTitle: appearance.title)
        }
        appearancePopup.selectItem(at: BoardExportAppearance.allCases.firstIndex(of: initialOptions.appearance) ?? 0)
        appearancePopup.target = self
        appearancePopup.action = #selector(optionsChanged)
        grid.addRow(with: [NSTextField(labelWithString: "Appearance:"), appearancePopup])

        for mode in BoardExportBackgroundMode.allCases {
            backgroundPopup.addItem(withTitle: mode.title)
        }
        backgroundPopup.selectItem(at: BoardExportBackgroundMode.allCases.firstIndex(of: initialOptions.backgroundMode) ?? 0)
        backgroundPopup.target = self
        backgroundPopup.action = #selector(optionsChanged)
        grid.addRow(with: [NSTextField(labelWithString: "Background:"), backgroundPopup])

        if format == .png {
            scalePopup.addItems(withTitles: ["1x (Standard)", "2x (Retina)", "3x (High-Res)"])
            let scaleIndex = initialOptions.scale <= 1 ? 0 : (initialOptions.scale >= 3 ? 2 : 1)
            scalePopup.selectItem(at: scaleIndex)
            scalePopup.target = self
            scalePopup.action = #selector(optionsChanged)
            grid.addRow(with: [NSTextField(labelWithString: "Resolution:"), scalePopup])
        }

        if hasSelection {
            selectionCheckbox.state = initialOptions.selectionOnly ? .on : .off
            selectionCheckbox.target = self
            selectionCheckbox.action = #selector(optionsChanged)
            grid.addRow(with: [NSGridCell.emptyContentView, selectionCheckbox])
        }

        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16)
        ])
    }

    @objc private func optionsChanged() {
        let appearanceIndex = appearancePopup.indexOfSelectedItem
        if BoardExportAppearance.allCases.indices.contains(appearanceIndex) {
            options.appearance = BoardExportAppearance.allCases[appearanceIndex]
        }

        let backgroundIndex = backgroundPopup.indexOfSelectedItem
        if BoardExportBackgroundMode.allCases.indices.contains(backgroundIndex) {
            options.backgroundMode = BoardExportBackgroundMode.allCases[backgroundIndex]
        }

        if scalePopup.numberOfItems > 0 {
            switch scalePopup.indexOfSelectedItem {
            case 0: options.scale = 1
            case 2: options.scale = 3
            default: options.scale = 2
            }
        }

        options.selectionOnly = selectionCheckbox.state == .on
    }
}

private extension DiagramNode {
    var exportWorldRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
