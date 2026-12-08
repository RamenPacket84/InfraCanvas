import CoreGraphics
import Foundation

enum MermaidCodec {
    static func exportMermaid(board: Board, direction: AutoLayoutDirection = .leftToRight) -> String {
        let dirToken = direction == .leftToRight ? "LR" : "TD"
        var lines: [String] = ["flowchart \(dirToken)"]

        let visibleNodes = board.nodes.filter { !$0.isHidden && !$0.shape.isBackgroundContainer }
        var idByNode: [DiagramNode.ID: String] = [:]
        var usedIDs: Set<String> = []

        for (index, node) in visibleNodes.enumerated() {
            let base = sanitizedID(from: node.title, fallback: "node\(index + 1)")
            var candidate = base
            var suffix = 2
            while !usedIDs.insert(candidate).inserted {
                candidate = "\(base)_\(suffix)"
                suffix += 1
            }
            idByNode[node.id] = candidate
        }

        var groupedNodeIDs: Set<DiagramNode.ID> = []
        for (groupIndex, group) in board.groups.enumerated() {
            let members = visibleNodes.filter { group.nodeIDs.contains($0.id) }
            guard !members.isEmpty else { continue }
            let groupID = sanitizedID(from: group.name, fallback: "group\(groupIndex + 1)")
            lines.append("    subgraph \(groupID)[\"\(escapedLabel(group.name))\"]")
            for node in members {
                groupedNodeIDs.insert(node.id)
                if let mermaidID = idByNode[node.id] {
                    lines.append("        \(nodeDeclaration(id: mermaidID, node: node))")
                }
            }
            lines.append("    end")
        }

        for node in visibleNodes where !groupedNodeIDs.contains(node.id) {
            if let mermaidID = idByNode[node.id] {
                lines.append("    \(nodeDeclaration(id: mermaidID, node: node))")
            }
        }

        for edge in board.edges {
            guard let sourceID = idByNode[edge.sourceNodeID],
                  let targetID = idByNode[edge.targetNodeID] else {
                continue
            }
            let arrow = mermaidArrow(for: edge)
            let trimmedLabel = edge.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if edge.showsLabel, !trimmedLabel.isEmpty {
                lines.append("    \(sourceID) \(arrow)|\"\(escapedLabel(trimmedLabel))\"| \(targetID)")
            } else {
                lines.append("    \(sourceID) \(arrow) \(targetID)")
            }
        }

        return lines.joined(separator: "\n")
    }

    static func importMermaid(_ source: String, boardName: String = "Imported Diagram") -> Board {
        var direction: AutoLayoutDirection = .leftToRight
        var nodesByKey: [String: DiagramNode] = [:]
        var nodeOrder: [String] = []
        var edges: [DiagramEdge] = []
        var subgraphStack: [(name: String, keys: [String])] = []
        var finishedSubgraphs: [(name: String, keys: [String])] = []

        func ensureNode(key: String, title: String? = nil, shape: NodeShape? = nil) -> DiagramNode {
            if var existing = nodesByKey[key] {
                if let title, !title.isEmpty, existing.title == key {
                    existing.title = title
                }
                if let shape, existing.shape == .roundedCard {
                    existing.shape = shape
                }
                nodesByKey[key] = existing
                return existing
            }

            let resolvedTitle = (title?.isEmpty == false ? title! : key)
            let resolvedShape = shape ?? inferredShape(for: resolvedTitle)
            let template = inferredTemplate(for: resolvedTitle, shape: resolvedShape)
            let node = DiagramNode(
                title: resolvedTitle,
                subtitle: template.subtitle,
                symbolName: template.symbolName,
                x: 0,
                y: 0,
                width: resolvedShape == .diamond ? 196 : 180,
                height: resolvedShape == .diamond ? 112 : 92,
                tint: template.tint,
                category: template.category,
                shape: resolvedShape,
                fillStyle: resolvedShape == .diamond || resolvedShape == .pill ? .tinted : .accentBar
            )
            nodesByKey[key] = node
            nodeOrder.append(key)
            if !subgraphStack.isEmpty {
                subgraphStack[subgraphStack.count - 1].keys.append(key)
            }
            return node
        }

        let rawLines = source.components(separatedBy: .newlines)
        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("%%") || trimmed.hasPrefix("style ") || trimmed.hasPrefix("classDef ") || trimmed.hasPrefix("class ") {
                continue
            }

            let lower = trimmed.lowercased()
            if lower.hasPrefix("flowchart ") || lower.hasPrefix("graph ") {
                let parts = trimmed.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2 {
                    let dir = parts[1].uppercased()
                    if dir == "TD" || dir == "TB" || dir == "BT" {
                        direction = .topToBottom
                    } else {
                        direction = .leftToRight
                    }
                }
                continue
            }

            if lower.hasPrefix("subgraph ") {
                let rest = String(trimmed.dropFirst("subgraph ".count)).trimmingCharacters(in: .whitespaces)
                let title = extractSubgraphTitle(from: rest)
                subgraphStack.append((name: title, keys: []))
                continue
            }

            if lower == "end" {
                if let completed = subgraphStack.popLast(), !completed.keys.isEmpty {
                    finishedSubgraphs.append(completed)
                }
                continue
            }

            if let parsedEdge = parseEdgeLine(trimmed) {
                let sourceSpec = parseNodeToken(parsedEdge.left)
                let targetSpec = parseNodeToken(parsedEdge.right)
                guard !sourceSpec.key.isEmpty, !targetSpec.key.isEmpty else { continue }

                let sourceNode = ensureNode(key: sourceSpec.key, title: sourceSpec.label, shape: sourceSpec.shape)
                let targetNode = ensureNode(key: targetSpec.key, title: targetSpec.label, shape: targetSpec.shape)
                let edge = DiagramEdge(
                    sourceNodeID: sourceNode.id,
                    targetNodeID: targetNode.id,
                    label: parsedEdge.label,
                    showsLabel: !parsedEdge.label.isEmpty,
                    startArrow: parsedEdge.bidirectional ? .filled : ConnectorArrowStyle.none,
                    endArrow: parsedEdge.hasEndArrow ? .filled : ConnectorArrowStyle.none,
                    style: .orthogonal,
                    kind: parsedEdge.isDashed ? .dependency : .generic
                )
                edges.append(edge)
                continue
            }

            let standalone = parseNodeToken(trimmed)
            if !standalone.key.isEmpty {
                _ = ensureNode(key: standalone.key, title: standalone.label, shape: standalone.shape)
            }
        }

        var nodes = nodeOrder.compactMap { nodesByKey[$0] }
        let layoutPositions = AutoLayoutEngine.layout(nodes: nodes, edges: edges, direction: direction)
        for index in nodes.indices {
            if let point = layoutPositions[nodes[index].id] {
                nodes[index].x = Double(point.x)
                nodes[index].y = Double(point.y)
            }
        }

        let groups: [DiagramGroup] = finishedSubgraphs.enumerated().compactMap { index, subgraph in
            let ids = Set(subgraph.keys.compactMap { nodesByKey[$0]?.id })
            guard ids.count >= 2 else { return nil }
            let tint = NodeTint.allCases[index % NodeTint.allCases.count]
            return DiagramGroup(name: subgraph.name, nodeIDs: ids, tint: tint, showsFrame: true)
        }

        return Board(
            name: boardName,
            nodes: nodes,
            edges: edges,
            groups: groups
        )
    }

    // MARK: - Helpers

    private struct ParsedNodeToken {
        var key: String
        var label: String?
        var shape: NodeShape?
    }

    private struct ParsedEdgeLine {
        var left: String
        var right: String
        var label: String
        var isDashed: Bool
        var hasEndArrow: Bool
        var bidirectional: Bool
    }

    private static func nodeDeclaration(id: String, node: DiagramNode) -> String {
        let label = "\"\(escapedLabel(node.title))\""
        switch node.shape {
        case .diamond:
            return "\(id){\(label)}"
        case .cylinder:
            return "\(id)[(\(label))]"
        case .pill:
            return "\(id)([\(label)])"
        case .rectangle:
            return "\(id)[\(label)]"
        case .roundedCard, .callout, .text, .container:
            return "\(id)(\(label))"
        }
    }

    private static func mermaidArrow(for edge: DiagramEdge) -> String {
        let isDashed = !edge.kind.dashPattern().isEmpty
        if edge.startArrow != .none && edge.endArrow != .none {
            return isDashed ? "<-.->" : "<-->"
        }
        if edge.endArrow == .none && edge.startArrow == .none {
            return isDashed ? "-.-" : "---"
        }
        return isDashed ? "-.->" : "-->"
    }

    private static func parseEdgeLine(_ line: String) -> ParsedEdgeLine? {
        // Match common Mermaid arrows: <-.->, <--> , -.-> , -.- , ==> , --> , ---
        // Also support inline labels: -->|label| or -- label -->
        let connectors: [(token: String, dashed: Bool, endArrow: Bool, bidirectional: Bool)] = [
            ("<-.->", true, true, true),
            ("<-->", false, true, true),
            ("-.->", true, true, false),
            ("==>", false, true, false),
            ("-->", false, true, false),
            ("-.-", true, false, false),
            ("---", false, false, false)
        ]

        for connector in connectors {
            if let range = line.range(of: connector.token) {
                var leftPart = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                var rightPart = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                var label = ""

                // Handle `-- label -->` syntax
                if connector.token == "-->", let dashRange = leftPart.range(of: " -- ") {
                    label = String(leftPart[dashRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    leftPart = String(leftPart[..<dashRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                }

                // Handle `|label|` syntax after arrow
                if rightPart.hasPrefix("|") {
                    let afterPipe = rightPart.dropFirst()
                    if let endPipe = afterPipe.firstIndex(of: "|") {
                        label = String(afterPipe[..<endPipe]).trimmingCharacters(in: .whitespaces)
                        rightPart = String(afterPipe[afterPipe.index(after: endPipe)...]).trimmingCharacters(in: .whitespaces)
                    }
                }

                label = stripQuotes(label)
                return ParsedEdgeLine(
                    left: leftPart,
                    right: rightPart,
                    label: label,
                    isDashed: connector.dashed,
                    hasEndArrow: connector.endArrow,
                    bidirectional: connector.bidirectional
                )
            }
        }

        return nil
    }

    private static func parseNodeToken(_ raw: String) -> ParsedNodeToken {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return ParsedNodeToken(key: "") }

        let delimiters: [(open: String, close: String, shape: NodeShape)] = [
            ("[(", ")]", .cylinder),
            ("([", "])", .pill),
            ("((", "))", .pill),
            ("{", "}", .diamond),
            ("[", "]", .rectangle),
            ("(", ")", .roundedCard)
        ]

        for delimiter in delimiters {
            if let openRange = token.range(of: delimiter.open),
               token.hasSuffix(delimiter.close) {
                let key = String(token[..<openRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let labelStart = openRange.upperBound
                let labelEnd = token.index(token.endIndex, offsetBy: -delimiter.close.count)
                guard labelStart <= labelEnd else { continue }
                let label = stripQuotes(String(token[labelStart..<labelEnd]).trimmingCharacters(in: .whitespaces))
                return ParsedNodeToken(
                    key: key.isEmpty ? label : key,
                    label: label,
                    shape: delimiter.shape
                )
            }
        }

        let cleanKey = token.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? token
        return ParsedNodeToken(key: cleanKey, label: nil, shape: nil)
    }

    private static func extractSubgraphTitle(from rest: String) -> String {
        if let open = rest.firstIndex(of: "["), let close = rest.lastIndex(of: "]"), open < close {
            let inner = String(rest[rest.index(after: open)..<close])
            return stripQuotes(inner.trimmingCharacters(in: .whitespaces))
        }
        return stripQuotes(rest)
    }

    private static func stripQuotes(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("\"") && text.hasSuffix("\"") && text.count >= 2 {
            text = String(text.dropFirst().dropLast())
        }
        return text
    }

    private static func inferredShape(for title: String) -> NodeShape {
        let lower = title.lowercased()
        if lower.contains("db") || lower.contains("database") || lower.contains("postgres") || lower.contains("mysql") || lower.contains("storage") {
            return .cylinder
        }
        if lower.hasSuffix("?") || lower.contains("decision") {
            return .diamond
        }
        if lower == "start" || lower == "end" {
            return .pill
        }
        return .roundedCard
    }

    private static func inferredTemplate(for title: String, shape: NodeShape) -> ComponentTemplate {
        let lower = title.lowercased()
        if shape == .cylinder {
            return ComponentTemplate.library.first { $0.title == "Database" } ?? .defaultTemplate
        }
        if shape == .diamond {
            return ComponentTemplate.library.first { $0.title == "Decision" } ?? .defaultTemplate
        }
        if lower.contains("cache") || lower.contains("redis") {
            return ComponentTemplate.library.first { $0.title == "Cache" } ?? .defaultTemplate
        }
        if lower.contains("queue") || lower.contains("kafka") || lower.contains("sqs") {
            return ComponentTemplate.library.first { $0.title == "Message Queue" } ?? .defaultTemplate
        }
        if lower.contains("firewall") || lower.contains("waf") {
            return ComponentTemplate.library.first { $0.title == "Firewall" } ?? .defaultTemplate
        }
        if lower.contains("router") || lower.contains("gateway") || lower.contains("lb") || lower.contains("balancer") {
            return ComponentTemplate.library.first { $0.title == "Load Balancer" } ?? .defaultTemplate
        }
        if lower.contains("api") || lower.contains("service") {
            return ComponentTemplate.library.first { $0.title == "API" } ?? .defaultTemplate
        }
        if lower.contains("user") || lower.contains("client") || lower.contains("browser") {
            return ComponentTemplate.library.first { $0.title == "Person" } ?? .defaultTemplate
        }
        return .defaultTemplate
    }

    private static func sanitizedID(from text: String, fallback: String) -> String {
        let allowed = text.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return "_"
        }
        let collapsed = String(allowed)
            .split(separator: "_")
            .joined(separator: "_")
        guard let first = collapsed.first else { return fallback }
        if first.isNumber {
            return "n_\(collapsed)"
        }
        return collapsed
    }

    private static func escapedLabel(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'")
    }
}
