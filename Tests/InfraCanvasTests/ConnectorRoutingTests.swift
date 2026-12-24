import CoreGraphics
import Foundation
import XCTest
@testable import InfraCanvas

final class ConnectorRoutingTests: XCTestCase {
    func testOrthogonalRouteChoosesFacingAnchorsForHorizontalNodes() {
        let source = CGRect(x: 0, y: 0, width: 100, height: 80)
        let target = CGRect(x: 300, y: 0, width: 100, height: 80)

        let route = ConnectorRouter.route(
            style: .orthogonal,
            sourceRect: source,
            targetRect: target,
            obstacleRects: [],
            options: testOptions
        )

        XCTAssertEqual(route.start.x, source.maxX, accuracy: 0.001)
        XCTAssertEqual(route.start.y, source.midY, accuracy: 0.001)
        XCTAssertEqual(route.end.x, target.minX, accuracy: 0.001)
        XCTAssertEqual(route.end.y, target.midY, accuracy: 0.001)
    }

    func testOrthogonalRouteChoosesFacingAnchorsForVerticalNodes() {
        let source = CGRect(x: 0, y: 0, width: 100, height: 80)
        let target = CGRect(x: 0, y: 260, width: 100, height: 80)

        let route = ConnectorRouter.route(
            style: .orthogonal,
            sourceRect: source,
            targetRect: target,
            obstacleRects: [],
            options: testOptions
        )

        XCTAssertEqual(route.start.x, source.midX, accuracy: 0.001)
        XCTAssertEqual(route.start.y, source.maxY, accuracy: 0.001)
        XCTAssertEqual(route.end.x, target.midX, accuracy: 0.001)
        XCTAssertEqual(route.end.y, target.minY, accuracy: 0.001)
    }

    func testOrthogonalRouteAvoidsMiddleNodeWhenChannelExists() {
        let source = CGRect(x: 0, y: 0, width: 100, height: 80)
        let middle = CGRect(x: 150, y: -20, width: 100, height: 120)
        let target = CGRect(x: 300, y: 0, width: 100, height: 80)
        let paddedMiddle = middle.insetBy(dx: -testOptions.obstaclePadding, dy: -testOptions.obstaclePadding)

        let route = ConnectorRouter.route(
            style: .orthogonal,
            sourceRect: source,
            targetRect: target,
            obstacleRects: [middle],
            options: testOptions
        )

        XCTAssertFalse(route.segments.contains { segmentIntersects($0, paddedMiddle) })
        XCTAssertTrue(route.points.contains { $0.y < paddedMiddle.minY || $0.y > paddedMiddle.maxY })
    }

    func testLabelCenterAvoidsObstacleNearRouteMidpoint() {
        let route = ConnectorRoute(points: [
            CGPoint(x: 100, y: 40),
            CGPoint(x: 300, y: 40)
        ])
        let labelSize = CGSize(width: 90, height: 28)
        let obstacle = CGRect(x: 155, y: 25, width: 90, height: 40)

        let labelCenter = ConnectorRouter.labelCenter(
            for: route,
            labelSize: labelSize,
            avoiding: [obstacle],
            gap: 8
        )
        let labelRect = CGRect(
            x: labelCenter.x - labelSize.width / 2,
            y: labelCenter.y - labelSize.height / 2,
            width: labelSize.width,
            height: labelSize.height
        )

        XCTAssertFalse(labelRect.intersects(obstacle.insetBy(dx: -4, dy: -4)))
        XCTAssertNotEqual(labelCenter.y, route.midpoint.y)
    }

    func testManualOrthogonalRouteUsesStoredSidesAndWaypoints() {
        let source = CGRect(x: 0, y: 0, width: 100, height: 80)
        let target = CGRect(x: 300, y: 0, width: 100, height: 80)
        let manualRoute = ManualConnectorRoute(
            sourceSide: .right,
            targetSide: .left,
            waypoints: [DiagramPoint(CGPoint(x: 200, y: 180))]
        )

        let route = ConnectorRouter.route(
            style: .orthogonal,
            sourceRect: source,
            targetRect: target,
            obstacleRects: [],
            manualRoute: manualRoute,
            options: testOptions
        )

        XCTAssertEqual(route.start, CGPoint(x: source.maxX, y: source.midY))
        XCTAssertEqual(route.end, CGPoint(x: target.minX, y: target.midY))
        XCTAssertTrue(route.points.contains(CGPoint(x: 200, y: 180)))
        XCTAssertTrue(route.segments.allSatisfy { $0.axis != nil })
    }

    func testDenseUnrelatedObstaclesDoNotMakeDragRoutingExpensive() {
        let obstacles = denseBoardObstacles()
        let startedAt = Date()

        for step in 0..<80 {
            let offset = CGFloat(step) * 2
            let source = CGRect(x: offset, y: 0, width: 100, height: 80)
            let target = CGRect(x: 420 + offset, y: 0, width: 100, height: 80)

            let route = ConnectorRouter.route(
                style: .orthogonal,
                sourceRect: source,
                targetRect: target,
                obstacleRects: obstacles,
                options: testOptions
            )

            XCTAssertEqual(route.start.x, source.maxX, accuracy: 0.001)
            XCTAssertEqual(route.end.x, target.minX, accuracy: 0.001)
        }

        let elapsedSeconds = Date().timeIntervalSince(startedAt)
        XCTAssertLessThan(
            elapsedSeconds,
            1.0,
            "Dense boards should not rebuild a large obstacle graph for every drag redraw."
        )
    }

    func testOrthogonalRouteValidatesObstaclesBeyondPerformanceLimit() {
        let source = CGRect(x: 0, y: 0, width: 100, height: 80)
        let target = CGRect(x: 1200, y: 0, width: 100, height: 80)
        let tallObstacle = CGRect(x: 130, y: -300, width: 30, height: 600)
        let middleObstacles = (0..<10).map { index in
            CGRect(x: 340 + CGFloat(index) * 55, y: -20, width: 30, height: 120)
        }
        let obstacles = [tallObstacle] + middleObstacles

        let route = ConnectorRouter.route(
            style: .orthogonal,
            sourceRect: source,
            targetRect: target,
            obstacleRects: obstacles,
            options: testOptions
        )

        for obstacle in obstacles {
            let paddedObstacle = obstacle.insetBy(
                dx: -testOptions.obstaclePadding,
                dy: -testOptions.obstaclePadding
            )
            XCTAssertFalse(
                route.segments.contains { segmentIntersects($0, paddedObstacle) },
                "Route intersects obstacle \(obstacle)"
            )
        }
    }

    func testDenseGridFallsBackToClearPerimeter() {
        let source = CGRect(x: 0, y: 0, width: 100, height: 80)
        let target = source.offsetBy(dx: 4000, dy: 0)
        let obstacles = (0..<80).map { index in
            CGRect(x: 200 + CGFloat(index) * 44, y: CGFloat(index) - 40, width: 20, height: 100)
        }
        var options = testOptions
        options.maximumObstacleCount = obstacles.count
        let route = ConnectorRouter.route(style: .orthogonal, sourceRect: source, targetRect: target,
                                          obstacleRects: obstacles, options: options)
        XCTAssertGreaterThan(route.points.count, 2)
        for obstacle in obstacles {
            let padded = obstacle.insetBy(dx: -options.obstaclePadding, dy: -options.obstaclePadding)
            XCTAssertFalse(route.segments.contains { segmentIntersects($0, padded) })
        }
    }

    private var testOptions: ConnectorRoutingOptions {
        ConnectorRoutingOptions(
            obstaclePadding: 8,
            channelPadding: 16,
            endpointLead: 20,
            bendPenalty: 90,
            backwardAnchorPenalty: 180,
            routingBoundsPadding: 160,
            maximumObstacleCount: 10
        )
    }

    private func denseBoardObstacles() -> [CGRect] {
        var obstacles: [CGRect] = []

        for row in 0..<12 {
            for column in 0..<14 {
                obstacles.append(
                    CGRect(
                        x: CGFloat(column) * 135,
                        y: 280 + CGFloat(row) * 110,
                        width: 96,
                        height: 72
                    )
                )
            }
        }

        return obstacles
    }

    private func segmentIntersects(_ segment: ConnectorSegment, _ rect: CGRect) -> Bool {
        let bounds = CGRect(
            x: min(segment.start.x, segment.end.x),
            y: min(segment.start.y, segment.end.y),
            width: abs(segment.end.x - segment.start.x),
            height: abs(segment.end.y - segment.start.y)
        )

        if segment.axis == .vertical {
            return bounds.insetBy(dx: -0.5, dy: 0).intersects(rect)
        }

        if segment.axis == .horizontal {
            return bounds.insetBy(dx: 0, dy: -0.5).intersects(rect)
        }

        return bounds.insetBy(dx: -0.5, dy: -0.5).intersects(rect)
    }

    func testCurvedRouteProducesCubicCurveAndSeparatesParallelOffsets() {
        let source = CGRect(x: 0, y: 0, width: 140, height: 80)
        let target = CGRect(x: 320, y: 0, width: 140, height: 80)

        let forward = ConnectorRouter.route(
            style: .curved,
            sourceRect: source,
            targetRect: target,
            obstacleRects: [],
            parallelOffset: -18
        )
        let reverse = ConnectorRouter.route(
            style: .curved,
            sourceRect: target,
            targetRect: source,
            obstacleRects: [],
            parallelOffset: 18
        )

        XCTAssertNotNil(forward.cubicCurve)
        XCTAssertNotNil(reverse.cubicCurve)
        XCTAssertGreaterThan(forward.points.count, 10)
        XCTAssertNotEqual(forward.midpoint.y, reverse.midpoint.y)
    }

    func testConnectorCrossingDetectorFindsInteriorPerpendicularCrossings() {
        let horizontal = ConnectorSegment(start: CGPoint(x: 0, y: 100), end: CGPoint(x: 300, y: 100))
        let crossingVertical = ConnectorSegment(start: CGPoint(x: 150, y: 0), end: CGPoint(x: 150, y: 200))
        let nearEndpointVertical = ConnectorSegment(start: CGPoint(x: 6, y: 0), end: CGPoint(x: 6, y: 200))
        let nonCrossingVertical = ConnectorSegment(start: CGPoint(x: 200, y: 0), end: CGPoint(x: 200, y: 80))

        let crossings = ConnectorCrossingDetector.horizontalCrossingXs(
            for: horizontal,
            against: [crossingVertical, nearEndpointVertical, nonCrossingVertical]
        )

        XCTAssertEqual(crossings, [150])
    }
}
