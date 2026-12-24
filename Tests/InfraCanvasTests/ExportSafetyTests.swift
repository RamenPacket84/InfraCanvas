import AppKit
import XCTest
@testable import InfraCanvas

@MainActor
final class ExportSafetyTests: XCTestCase {
    func testPNGDimensionsCheckScaledSizeAndMemoryWithoutAllocating() throws {
        let limit = try PNGDimensions(size: CGSize(width: 4096, height: 4096), scale: 2)
        XCTAssertEqual(limit.width, 8192)
        XCTAssertEqual(limit.bytesPerRow, 32768)
        XCTAssertEqual(try PNGDimensions(size: CGSize(width: 8.1, height: 5), scale: 2).width, 17)
        for width in [CGFloat.nan, .infinity, .greatestFiniteMagnitude, -1, 0, 32769] {
            XCTAssertThrowsError(try PNGDimensions(size: CGSize(width: width, height: 10), scale: 1))
        }
        XCTAssertThrowsError(try PNGDimensions(size: CGSize(width: 4096, height: 4096.1), scale: 2))
        XCTAssertThrowsError(try PNGDimensions(size: CGSize(width: 1, height: 1), scale: .nan))
    }

    private func sample() -> Board {
        let nodes = [0.0, 300, 40_000].map {
            DiagramNode(title: "Device", subtitle: "", symbolName: "server.rack",
                        x: $0, y: 0, width: 160, height: 80, tint: .blue, category: .device)
        }
        var edge = DiagramEdge(sourceNodeID: nodes[0].id, targetNodeID: nodes[1].id,
                               label: "Link", style: .orthogonal)
        edge.kind = .vpn
        edge.manualRoute = ManualConnectorRoute(sourceSide: .right, targetSide: .left,
                                               waypoints: [DiagramPoint(CGPoint(x: 225, y: 40))])
        let other = DiagramEdge(sourceNodeID: nodes[1].id, targetNodeID: nodes[2].id, label: "")
        let groups = [DiagramGroup(name: "Pair", nodeIDs: [nodes[0].id, nodes[1].id], showsFrame: false),
                      DiagramGroup(name: "All", nodeIDs: Set(nodes.map(\.id)))]
        return Board(name: "Export", nodes: nodes, edges: [edge, other], groups: groups,
                     backgroundStyle: .solid, lineJumpsEnabled: false)
    }

    func testSelectionRetainsBoardAndConnectorSettings() throws {
        let board = sample()
        let store = BoardStore(board: board)
        store.selectNodes(Set(board.nodes.prefix(2).map(\.id)))
        let selected = store.boardForExport(selectionOnly: true)
        var expected = board
        expected.nodes.removeLast()
        expected.edges.removeLast()
        expected.groups.removeLast()
        XCTAssertEqual(selected, expected)
        XCTAssertEqual(store.board, board)
        let data = try BoardExportRenderer(board: selected).pngData()
        XCTAssertNotNil(NSBitmapImageRep(data: data))
    }

    func testOversizedPNGLeavesExistingFileUntouchedAndAllowsVectorExports() throws {
        let renderer = BoardExportRenderer(board: sample())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("existing".utf8)
        try original.write(to: url)
        XCTAssertThrowsError(try renderer.writePNG(to: url)) { error in
            XCTAssertTrue(error.localizedDescription.contains("PDF"))
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertTrue(renderer.svgString().contains("<svg"))
        try renderer.writePDF(to: url)
        XCTAssertTrue(try Data(contentsOf: url).starts(with: Data("%PDF".utf8)))
    }
}
