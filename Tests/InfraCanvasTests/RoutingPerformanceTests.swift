import AppKit
import TerraformImport
import XCTest
@testable import InfraCanvas

final class RoutingPerformanceTests: XCTestCase {
    /// Exercise the same family-to-family reference that creates 40,000 straight edges in Dependency View.
    private func dependencyBoard() throws -> Board {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tf")
        defer { try? FileManager.default.removeItem(at: url) }
        try """
        resource "aws_instance" "a" { count = 200 }
        resource "aws_instance" "b" {
          count = 200
          depends_on = [aws_instance.a]
        }
        """.write(to: url, atomically: true, encoding: .utf8)
        return try TerraformDiagramBuilder.build(TerraformImporter.load(url), options: .init(mode: .dependency)).board
    }

    private func grid(count: Int) -> Board {
        let columns = 10
        let nodes = (0..<count).map { index in
            DiagramNode(title: "Node", subtitle: "", symbolName: "server.rack",
                        x: Double(index % columns) * 240, y: Double(index / columns) * 160,
                        width: 160, height: 80, tint: .blue, category: .device)
        }
        let edges = (1..<count).map { index in
            let prior = index % columns == 0 ? index - columns : index - 1
            return DiagramEdge(sourceNodeID: nodes[prior].id, targetNodeID: nodes[index].id,
                               label: "", style: .orthogonal)
        }
        return Board(name: "Grid", nodes: nodes, edges: edges)
    }

    func testColdRouting() throws {
        let dense = try dependencyBoard()
        XCTAssertEqual(dense.nodes.count, 400)
        XCTAssertEqual(dense.edges.count, 40_000)
        let repeats = ProcessInfo.processInfo.environment["INFRACANVAS_BENCHMARK"] == "1" ? 3 : 1
        for board in [50, 200, 400, 1000].map({ grid(count: $0) }) + [dense] {
            var samples = [Double]()
            for _ in 0..<repeats {
                let start = ProcessInfo.processInfo.systemUptime
                let routes = BoardRouteCache.computeRoutes(for: board)
                samples.append(ProcessInfo.processInfo.systemUptime - start)
                XCTAssertEqual(routes.count, board.edges.count)
                XCTAssertTrue(routes.values.allSatisfy { $0.points.count >= 2 })
            }
            let seconds = samples.sorted()[repeats / 2]
            print("Cold routing: \(board.nodes.count) nodes, \(board.edges.count) edges, \(seconds) seconds")
        }
    }

    func testObstaclesEvaluatedOnlyForAutomaticElbows() {
        var requests = 0
        func obstacles() -> [CGRect] {
            requests += 1
            return []
        }
        let source = CGRect(x: 0, y: 0, width: 80, height: 40)
        let target = source.offsetBy(dx: 360, dy: 0)
        let manual = ManualConnectorRoute(sourceSide: .right, targetSide: .left,
                                          waypoints: [DiagramPoint(CGPoint(x: 180, y: 20))])
        for style in [ConnectorStyle.straight, .curved, .orthogonal] {
            _ = ConnectorRouter.route(style: style, sourceRect: source, targetRect: target,
                                      obstacleRects: obstacles(), manualRoute: style == .orthogonal ? manual : nil)
        }
        XCTAssertEqual(requests, 0)
        _ = ConnectorRouter.route(style: .orthogonal, sourceRect: source, targetRect: target,
                                  obstacleRects: obstacles())
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testDragReusesUnaffectedRoutesAndTracksOldAndNewObstacles() {
        let cache = BoardRouteCache()
        var board = grid(count: 50)
        board.edges[0].targetNodeID = board.nodes[2].id
        board.edges[1].style = .curved
        board.nodes[1].y = -900
        let original = cache.routes(for: board)
        board.nodes[1].y = 0
        let blocked = cache.routes(for: board)
        XCTAssertNotEqual(original[board.edges[0].id], blocked[board.edges[0].id])
        XCTAssertEqual(blocked, BoardRouteCache.computeRoutes(for: board))
        XCTAssertLessThan(cache.lastRoutedEdgeCount, board.edges.count)
        board.nodes[1].isHidden = true
        XCTAssertEqual(cache.routes(for: board), BoardRouteCache.computeRoutes(for: board))
        XCTAssertNil(cache.routes(for: board)[board.edges[1].id])
        board.nodes[1].isHidden = false
        board.nodes[1].y = -900
        XCTAssertEqual(cache.routes(for: board), original)
        board.edges[0].kind = .dependency
        XCTAssertEqual(cache.routes(for: board), original)
        XCTAssertEqual(cache.lastRoutedEdgeCount, 0)
    }

    @MainActor
    func testDenseDragOnlyReroutesIncidentEdges() throws {
        var board = try dependencyBoard()
        let cache = BoardRouteCache()
        _ = cache.routes(for: board)
        board.nodes[0].x += 20
        let updated = cache.routes(for: board)
        XCTAssertEqual(cache.lastRoutedEdgeCount, 200)
        XCTAssertEqual(updated, BoardRouteCache.computeRoutes(for: board))
    }
}
