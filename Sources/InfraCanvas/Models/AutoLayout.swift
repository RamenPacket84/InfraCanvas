import CoreGraphics
import Foundation

enum AutoLayoutDirection: String, CaseIterable, Identifiable, Sendable {
    case leftToRight
    case topToBottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftToRight: "Left to Right"
        case .topToBottom: "Top to Bottom"
        }
    }
}

enum AutoLayoutEngine {
    static func layout(
        nodes: [DiagramNode],
        edges: [DiagramEdge],
        direction: AutoLayoutDirection = .leftToRight,
        horizontalGap: Double = 96,
        verticalGap: Double = 64
    ) -> [DiagramNode.ID: CGPoint] {
        let movableNodes = nodes.filter { !$0.isHidden && !$0.isLocked && !$0.shape.isBackgroundContainer }
        guard !movableNodes.isEmpty else { return [:] }

        let nodeIDs = Set(movableNodes.map(\.id))
        var outgoing: [DiagramNode.ID: [DiagramNode.ID]] = [:]
        var inDegree: [DiagramNode.ID: Int] = Dictionary(uniqueKeysWithValues: movableNodes.map { ($0.id, 0) })

        for edge in edges where nodeIDs.contains(edge.sourceNodeID) && nodeIDs.contains(edge.targetNodeID) && edge.sourceNodeID != edge.targetNodeID {
            outgoing[edge.sourceNodeID, default: []].append(edge.targetNodeID)
            inDegree[edge.targetNodeID, default: 0] += 1
        }

        // Kahn topological layering with cycle fallback.
        var layerOf: [DiagramNode.ID: Int] = [:]
        var queue = movableNodes.filter { (inDegree[$0.id] ?? 0) == 0 }.map(\.id)
        if queue.isEmpty, let first = movableNodes.first {
            queue = [first.id]
        }

        var remainingInDegree = inDegree
        var visited: Set<DiagramNode.ID> = []
        var cursor = 0

        while visited.count < movableNodes.count {
            if cursor >= queue.count {
                if let nextUnvisited = movableNodes.first(where: { !visited.contains($0.id) }) {
                    queue.append(nextUnvisited.id)
                } else {
                    break
                }
            }

            let current = queue[cursor]
            cursor += 1
            guard visited.insert(current).inserted else { continue }

            let currentLayer = layerOf[current] ?? 0
            layerOf[current] = currentLayer

            for neighbor in outgoing[current] ?? [] {
                if !visited.contains(neighbor) {
                    layerOf[neighbor] = max(layerOf[neighbor] ?? 0, currentLayer + 1)
                    remainingInDegree[neighbor, default: 1] -= 1
                    if remainingInDegree[neighbor, default: 0] <= 0 {
                        queue.append(neighbor)
                    }
                }
            }
        }

        let maxLayer = layerOf.values.max() ?? 0
        var layers: [[DiagramNode]] = Array(repeating: [], count: maxLayer + 1)
        for node in movableNodes {
            let layer = min(max(layerOf[node.id] ?? 0, 0), maxLayer)
            layers[layer].append(node)
        }

        var positions: [DiagramNode.ID: CGPoint] = [:]

        switch direction {
        case .leftToRight:
            var currentX = 64.0
            let maxColumnHeight = layers.map { column in
                column.reduce(0.0) { $0 + $1.height } + Double(max(column.count - 1, 0)) * verticalGap
            }.max() ?? 0

            for column in layers where !column.isEmpty {
                let colWidth = column.map(\.width).max() ?? 180
                let colHeight = column.reduce(0.0) { $0 + $1.height } + Double(max(column.count - 1, 0)) * verticalGap
                // AppKit world Y grows upward: place first node near top.
                var topY = 64.0 + maxColumnHeight - (maxColumnHeight - colHeight) / 2

                for node in column {
                    let y = topY - node.height
                    positions[node.id] = CGPoint(x: currentX + (colWidth - node.width) / 2, y: y)
                    topY = y - verticalGap
                }
                currentX += colWidth + horizontalGap
            }

        case .topToBottom:
            let totalHeight = layers.reduce(0.0) { total, row in
                total + (row.map(\.height).max() ?? 92)
            } + Double(max(layers.count - 1, 0)) * verticalGap

            let maxRowWidth = layers.map { row in
                row.reduce(0.0) { $0 + $1.width } + Double(max(row.count - 1, 0)) * horizontalGap
            }.max() ?? 0

            var topY = 64.0 + totalHeight
            for row in layers where !row.isEmpty {
                let rowHeight = row.map(\.height).max() ?? 92
                let rowWidth = row.reduce(0.0) { $0 + $1.width } + Double(max(row.count - 1, 0)) * horizontalGap
                var currentX = 64.0 + (maxRowWidth - rowWidth) / 2

                for node in row {
                    let y = topY - rowHeight + (rowHeight - node.height) / 2
                    positions[node.id] = CGPoint(x: currentX, y: y)
                    currentX += node.width + horizontalGap
                }
                topY -= (rowHeight + verticalGap)
            }
        }

        return positions
    }
}
