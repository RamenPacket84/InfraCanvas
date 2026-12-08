import CoreGraphics
import Foundation

enum ResizeHandle: String, CaseIterable, Equatable, Sendable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    var isCorner: Bool {
        switch self {
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            true
        case .top, .bottom, .left, .right:
            false
        }
    }

    func anchorPoint(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:
            CGPoint(x: rect.minX, y: rect.maxY)
        case .top:
            CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight:
            CGPoint(x: rect.maxX, y: rect.maxY)
        case .right:
            CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight:
            CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom:
            CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft:
            CGPoint(x: rect.minX, y: rect.minY)
        case .left:
            CGPoint(x: rect.minX, y: rect.midY)
        }
    }
}

enum AlignmentGuideAxis: Equatable, Sendable {
    case vertical
    case horizontal
}

struct AlignmentGuide: Equatable, Sendable {
    var axis: AlignmentGuideAxis
    var coordinate: CGFloat
    var start: CGFloat
    var end: CGFloat
}

struct SmartAlignmentResult: Equatable, Sendable {
    var snappedDelta: CGSize
    var guides: [AlignmentGuide]
}

enum SmartAlignmentEngine {
    static func align(
        movingBounds: CGRect,
        against otherRects: [CGRect],
        threshold: CGFloat = 6
    ) -> SmartAlignmentResult {
        guard !otherRects.isEmpty, threshold > 0 else {
            return SmartAlignmentResult(snappedDelta: .zero, guides: [])
        }

        let xMatch = bestAxisMatch(
            movingCandidates: [movingBounds.minX, movingBounds.midX, movingBounds.maxX],
            movingSpan: (movingBounds.minY, movingBounds.maxY),
            otherRects: otherRects,
            axis: .vertical,
            threshold: threshold
        )

        let yMatch = bestAxisMatch(
            movingCandidates: [movingBounds.minY, movingBounds.midY, movingBounds.maxY],
            movingSpan: (movingBounds.minX, movingBounds.maxX),
            otherRects: otherRects,
            axis: .horizontal,
            threshold: threshold
        )

        var guides: [AlignmentGuide] = []
        let dx = xMatch?.delta ?? 0
        let dy = yMatch?.delta ?? 0

        if let xMatch {
            let shiftedMinY = movingBounds.minY + dy
            let shiftedMaxY = movingBounds.maxY + dy
            guides.append(
                AlignmentGuide(
                    axis: .vertical,
                    coordinate: xMatch.targetCoordinate,
                    start: min(xMatch.otherMinSpan, shiftedMinY) - 12,
                    end: max(xMatch.otherMaxSpan, shiftedMaxY) + 12
                )
            )
        }

        if let yMatch {
            let shiftedMinX = movingBounds.minX + dx
            let shiftedMaxX = movingBounds.maxX + dx
            guides.append(
                AlignmentGuide(
                    axis: .horizontal,
                    coordinate: yMatch.targetCoordinate,
                    start: min(yMatch.otherMinSpan, shiftedMinX) - 12,
                    end: max(yMatch.otherMaxSpan, shiftedMaxX) + 12
                )
            )
        }

        return SmartAlignmentResult(
            snappedDelta: CGSize(width: dx, height: dy),
            guides: guides
        )
    }

    private struct AxisMatch {
        var delta: CGFloat
        var targetCoordinate: CGFloat
        var otherMinSpan: CGFloat
        var otherMaxSpan: CGFloat
    }

    private static func bestAxisMatch(
        movingCandidates: [CGFloat],
        movingSpan: (CGFloat, CGFloat),
        otherRects: [CGRect],
        axis: AlignmentGuideAxis,
        threshold: CGFloat
    ) -> AxisMatch? {
        var bestDistance = threshold + 0.0001
        var bestDelta: CGFloat?
        var bestTarget: CGFloat?

        for other in otherRects {
            let targets: [CGFloat] = axis == .vertical
                ? [other.minX, other.midX, other.maxX]
                : [other.minY, other.midY, other.maxY]

            for movingValue in movingCandidates {
                for targetValue in targets {
                    let delta = targetValue - movingValue
                    let distance = abs(delta)
                    if distance < bestDistance {
                        bestDistance = distance
                        bestDelta = delta
                        bestTarget = targetValue
                    }
                }
            }
        }

        guard let delta = bestDelta, let target = bestTarget else { return nil }

        var minSpan = movingSpan.0
        var maxSpan = movingSpan.1
        for other in otherRects {
            let targets: [CGFloat] = axis == .vertical
                ? [other.minX, other.midX, other.maxX]
                : [other.minY, other.midY, other.maxY]
            if targets.contains(where: { abs($0 - target) < 0.5 }) {
                if axis == .vertical {
                    minSpan = min(minSpan, other.minY)
                    maxSpan = max(maxSpan, other.maxY)
                } else {
                    minSpan = min(minSpan, other.minX)
                    maxSpan = max(maxSpan, other.maxX)
                }
            }
        }

        return AxisMatch(
            delta: delta,
            targetCoordinate: target,
            otherMinSpan: minSpan,
            otherMaxSpan: maxSpan
        )
    }
}
