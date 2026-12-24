import Foundation

enum TerraformLayout {
    // Lay out immediate siblings in local coordinates. Fit each enclosing zone once,
    // then translate descendants to AppKit world coordinates in preorder.
    static func arrange(nodes input: [String: DiagramNode], tiers: [String: TerraformMapping.Tier],
                        parents: [String: String], availability: [String: String],
                        shared: [String: Set<String>], edges: [DiagramEdge],
                        options: TerraformDiagramOptions) throws -> [DiagramNode] {
        var nodes = input
        let children = Dictionary(grouping: input.keys.sorted()) { parents[$0] ?? "" }
        var ranks = [String: Int]()
        if options.automaticallyArrange && options.mode == .dependency {
            let cards = input.keys.sorted().compactMap { input[$0] }
            let positions = AutoLayoutEngine.layout(nodes: cards, edges: edges)
            let centers = cards.compactMap { card in positions[card.id].map { $0.x + card.width / 2 } }
            let columns = Set(centers).sorted()
            let indices = Dictionary(uniqueKeysWithValues: columns.enumerated().map { ($1, $0) })
            for (key, node) in input {
                if let x = positions[node.id]?.x { ranks[key] = indices[x + node.width / 2] }
            }
        } else if options.automaticallyArrange {
            ranks = tiers.mapValues(\.rawValue)
        }
        func pack(_ parent: String) throws {
            try Task.checkCancellation()
            guard let ids = children[parent] else { return }
            for id in ids where children[id] != nil { try pack(id) }
            let groups = Dictionary(grouping: ids) { ranks[$0] ?? 0 }
            // Share a row baseline across tier columns. Keep the original compact
            // packer for flat boards and missing AZs.
            let zones = ids.filter { nodes[$0]!.shape == .container }
            let azs = Set(zones.compactMap { availability[$0] }).sorted()
            let align = options.automaticallyArrange && options.mode == .architecture &&
                !parent.isEmpty && azs.count > 1 && zones.allSatisfy { availability[$0] != nil }
            var rows = [String: Int]()
            if align {
                // Even slots are AZs. Odd slots are gaps between them. Only
                // occupied slots contribute height, including for three or more AZs.
                let rowIndex = Dictionary(uniqueKeysWithValues: azs.enumerated().map { ($1, $0 * 2) })
                for id in ids {
                    if let az = availability[id] {
                        rows[id] = rowIndex[az]
                    } else {
                        let span = (shared[id] ?? []).compactMap { availability[$0].flatMap { rowIndex[$0] } }
                        let first = span.min() ?? 0
                        let last = span.max() ?? (azs.count - 1) * 2
                        let middle = (first + last) / 2
                        rows[id] = middle.isMultiple(of: 2) ? max(first + 1, middle - 1) : middle
                    }
                }
            }
            var columns = [[String]]()
            for rank in groups.keys.sorted() {
                var items = groups[rank]!
                // Shared services sit between the AZs they span.
                let zones = items.filter { nodes[$0]!.shape == .container }
                if !align && zones.count > 1 {
                    items = Array(zones.prefix(zones.count / 2)) + items.filter { nodes[$0]!.shape != .container }
                        + Array(zones.suffix(zones.count - zones.count / 2))
                }
                if align && !zones.isEmpty {
                    columns.append(items)
                    continue
                }
                let limit = max(4, Int(ceil(sqrt(Double(items.count) * 1.5))))
                for start in stride(from: 0, to: items.count, by: limit) {
                    columns.append(Array(items[start..<min(start + limit, items.count)]))
                }
            }
            // Cells with several components stack locally. The tallest cell
            // determines that AZ's row height, including nested content.
            var offsets = [String: Double]()
            var matrixHeight = 0.0
            if align {
                // Standalone columns such as gateways can span several rows
                // without stretching the shared service band.
                let cells = columns.filter { column in
                    column.contains { availability[$0] != nil }
                }.map { Dictionary(grouping: $0) { rows[$0]! } }
                var rowHeights = [Int: Double]()
                func stackHeight(_ items: [String]) -> Double {
                    items.reduce(-32.0) { $0 + nodes[$1]!.height + 32 }
                }
                for column in cells {
                    for (row, items) in column {
                        rowHeights[row] = max(rowHeights[row] ?? 0, stackHeight(items))
                    }
                }
                for row in rowHeights.keys.sorted() {
                    let rowHeight = rowHeights[row]!
                    for column in cells {
                        guard let items = column[row] else { continue }
                        var offset = matrixHeight + (rowHeight - stackHeight(items)) / 2
                        for id in items {
                            offsets[id] = offset
                            offset += nodes[id]!.height + 32
                        }
                    }
                    matrixHeight += rowHeight + 32
                }
                matrixHeight -= 32
            }
            let heights = columns.map { column in
                column.reduce(0.0) { $0 + nodes[$1]!.height } + Double(column.count - 1) * 32
            }
            let height = max(matrixHeight, heights.max() ?? 0)
            let widths = columns.map { column in column.map { nodes[$0]!.width }.max() ?? 0 }
            let gaps = columns.dropLast().map { column -> Double in
                // Keep the midpoint of the native elbow outside the next subnet.
                align && tiers[column[0]] == .target ? 96 : 64
            }
            let width = widths.reduce(0,+) + gaps.reduce(0,+)
            var x = 64.0
            let y = parent.isEmpty ? 64.0 : 32.0
            if var zone = nodes[parent] {
                zone.width = max(zone.width, width + 64)
                zone.height = height + (options.mode == .architecture && options.automaticallyArrange ? 112 : 128)
                nodes[parent] = zone
                x = (zone.width - width) / 2
            }
            for (index, column) in columns.enumerated() {
                var top = y + (height + heights[index]) / 2
                for id in column {
                    var node = nodes[id]!
                    node.x = x + (widths[index] - node.width) / 2
                    if let offset = offsets[id] { top = y + (height + matrixHeight) / 2 - offset }
                    node.y = top - node.height
                    nodes[id] = node
                    top = node.y - 32
                }
                if index < gaps.count { x += widths[index] + gaps[index] }
            }
        }
        try pack("")
        var result = [DiagramNode]()
        func append(_ parent: String, origin: CGPoint) {
            for id in children[parent] ?? [] {
                var node = nodes[id]!
                node.x += origin.x
                node.y += origin.y
                result.append(node)
                append(id, origin: node.position)
            }
        }
        append("", origin: .zero)
        return result
    }
}
