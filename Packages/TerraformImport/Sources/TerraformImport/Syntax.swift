import Foundation
import TreeSitter
import TreeSitterHCL

indirect enum Expression {
    case literal(TerraformValue), tuple([Self]), object([(String, Self)])
    case traversal(String, [Step], TerraformLocation), template([Self]), conditional(Self, Self, Self)
    case indentedTemplate([Self]), stringSet(Self), symbolic([Self])

    enum Step { case field(String), index(Expression), splat }
}

struct Attribute {
    let name: String
    let syntax: TerraformExpression
    let expression: Expression
    let location: TerraformLocation
}

struct Block {
    let kind: String
    let labels: [String]
    let location: TerraformLocation
    var attributes = [Attribute]()
    var blocks = [Block]()
    func attribute(_ name: String) -> Attribute? { attributes.first { $0.name == name } }
}

private extension TSNode {
    var kind: String { String(cString: ts_node_type(self)) }
    var children: [TSNode] {
        (0..<ts_node_named_child_count(self)).map { ts_node_named_child(self, $0) }.filter { $0.kind != "comment" }
    }
}

struct HCLReader {
    let data: Data
    let file: String
    var lineOffset = 0
    var recoveryDepth = 0
    var diagnostics = [TerraformDiagnostic]()

    mutating func parse() throws -> [Block] {
        guard let parser = ts_parser_new() else { throw CocoaError(.fileReadUnknown) }
        defer { ts_parser_delete(parser) }
        guard ts_parser_set_language(parser, tree_sitter_hcl()) else { throw CocoaError(.fileReadUnknown) }
        let tree = data.withUnsafeBytes { bytes in
            ts_parser_parse_string(parser, nil, bytes.bindMemory(to: CChar.self).baseAddress, UInt32(data.count))
        }
        guard let tree else { throw CocoaError(.fileReadUnknown) }
        defer { ts_tree_delete(tree) }
        let root = ts_tree_root_node(tree)
        var blocks = [Block]()
        var stack = [root]
        while let node = stack.popLast() {
            try Task.checkCancellation()
            switch node.kind {
            case "block":
                if let block = block(node, depth: 0) { blocks.append(block) }
            case "ERROR":
                warn(.syntax, node)
                // Scanner recovery can absorb the next declaration into a single ERROR.
                // Restart only at a line beginning with a top-level block keyword.
                let range = Int(ts_node_start_byte(node))..<Int(ts_node_end_byte(node))
                if recoveryDepth < 8, let offset = recoveryStart(in: range) {
                    var retry = HCLReader(data: Data(data[offset..<range.upperBound]), file: file,
                                          lineOffset: lineOffset + data[..<offset].filter { $0 == 10 }.count,
                                          recoveryDepth: recoveryDepth + 1)
                    blocks += try retry.parse()
                    diagnostics += retry.diagnostics
                } else { stack += node.children.filter { $0.kind == "block" }.reversed() }
            case "config_file", "body":
                stack += node.children.reversed()
            default: warn(.syntax, node)
            }
        }
        return blocks
    }

    private func recoveryStart(in range: Range<Int>) -> Int? {
        let keywords = ["resource", "data", "module", "output", "locals", "terraform", "variable", "provider"]
        for newline in range where data[newline] == 10 {
            let start = newline + 1
            let word = data[start..<range.upperBound].prefix(while: { (97...122).contains($0) })
            if keywords.contains(String(decoding: word, as: UTF8.self)) { return start }
        }
        return nil
    }

    private func location(_ node: TSNode) -> TerraformLocation {
        let point = ts_node_start_point(node)
        return .init(file: file, line: lineOffset + Int(point.row) + 1, column: Int(point.column) + 1)
    }

    private func text(_ node: TSNode) -> String {
        slice(Int(ts_node_start_byte(node)), Int(ts_node_end_byte(node)))
    }

    private func slice(_ start: Int, _ end: Int) -> String {
        String(decoding: data[start..<end], as: UTF8.self)
    }

    private mutating func warn(_ code: TerraformDiagnostic.Code, _ node: TSNode) {
        diagnostics.append(.init(severity: code == .syntax ? .error : .warning, code: code, location: location(node)))
    }

    private mutating func block(_ node: TSNode, depth: Int) -> Block? {
        guard depth < 64 else { warn(.evaluationLimit, node); return nil }
        let children = node.children
        guard let first = children.first else { warn(.syntax, node); return nil }
        if ts_node_has_error(node) { warn(.syntax, node) }
        let labels = children.dropFirst().prefix { $0.kind == "identifier" || $0.kind == "string_lit" }
            .map { $0.kind == "identifier" ? text($0) : String(text($0).dropFirst().dropLast()) }
        var result = Block(kind: text(first), labels: labels, location: location(node))
        var seen = Set<String>()
        for item in children.first(where: { $0.kind == "body" })?.children ?? [] {
            let parts = item.children
            if item.kind == "attribute", parts.count == 2 {
                let name = text(parts[0])
                guard seen.insert(name).inserted else { warn(.duplicate, item); continue }
                result.attributes.append(.init(name: name, syntax: syntax(parts[1], depth: 0), expression: expression(parts[1], depth: 0), location: location(item)))
            } else if item.kind == "block", let nested = block(item, depth: depth + 1) {
                result.blocks.append(nested)
            } else { warn(.syntax, item) }
        }
        return result
    }

    private func syntax(_ node: TSNode, depth: Int) -> TerraformExpression {
        let kind = node.kind
        let leaf = ["string_lit", "numeric_lit", "template_literal", "bool_lit", "heredoc_identifier", "ERROR"].contains(kind)
        let children = depth >= 96 || leaf ? [] : (0..<ts_node_child_count(node)).compactMap { index -> TerraformExpression? in
            let child = ts_node_child(node, index)
            return child.kind == "comment" ? nil : syntax(child, depth: depth + 1)
        }
        return .init(kind: kind, identifier: kind == "identifier" ? text(node) : nil, children: children)
    }

    private mutating func expression(_ node: TSNode, depth: Int) -> Expression {
        guard depth < 96 else { warn(.evaluationLimit, node); return .symbolic([]) }
        let parts = node.children
        let next = depth + 1
        if ts_node_is_missing(node) { warn(.syntax, node); return .symbolic([]) }
        switch node.kind {
        case "literal_value", "template_expr", "collection_value", "expression", "operation":
            if parts.count == 1 { return expression(parts[0], depth: next) }
            if let base = parts.first, base.kind == "variable_expr" {
                return traversal(base, suffix: parts.dropFirst(), depth: depth)
            }
        case "variable_expr": return .traversal(text(node), [], location(node))
        case "string_lit":
            if let value = try? JSONDecoder().decode(String.self, from: Data(text(node).utf8)) {
                return .literal(.string(unescapeTemplate(value)))
            }
        case "numeric_lit", "unary_operation":
            if let value = Double(text(node)), value.isFinite { return .literal(.number(value)) }
        case "bool_lit": return .literal(.bool(text(node) == "true"))
        case "null_lit": return .literal(.null)
        case "tuple": return .tuple(parts.filter { $0.kind == "expression" }.map { expression($0, depth: next) })
        case "object":
            var entries = [(String, Expression)]()
            for entry in parts where entry.kind == "object_elem" {
                let pair = entry.children
                guard pair.count == 2 else { warn(.syntax, entry); return .symbolic([]) }
                let key: String
                if pair[0].children.count == 1, pair[0].children.first?.kind == "variable_expr" {
                    key = text(pair[0])
                } else if pair[0].children.first?.children.first?.kind == "string_lit",
                          case .literal(.string(let literal)) = expression(pair[0], depth: next) {
                    key = literal
                } else {
                    warn(.unsupportedExpression, entry)
                    return .symbolic(parts.map { expression($0, depth: next) })
                }
                entries.append((key, expression(pair[1], depth: next)))
            }
            return .object(entries)
        case "conditional" where parts.count == 3:
            return .conditional(expression(parts[0], depth: next), expression(parts[1], depth: next), expression(parts[2], depth: next))
        case "function_call" where parts.first.map(text) == "toset":
            if let args = parts.last?.children, args.count == 1 { return .stringSet(expression(args[0], depth: next)) }
        case "quoted_template", "heredoc_template":
            let heredoc = node.kind == "heredoc_template"
            if !parts.contains(where: { $0.kind == "template_directive" || $0.children.contains(where: { $0.kind == "strip_marker" }) }),
               let first = parts.first, let last = parts.last {
                var start = Int(ts_node_end_byte(first))
                var end = Int(ts_node_start_byte(last))
                if heredoc, parts.count >= 3 {
                    start = Int(ts_node_end_byte(parts[1]))
                    guard start <= end else { warn(.syntax, node); return .symbolic([]) }
                    if data[start..<end].first == 13 { start += 1 }
                    if start < end && data[start] == 10 { start += 1 }
                    while end > start && (data[end-1] == 32 || data[end-1] == 9) { end -= 1 }
                }
                var segments = [Expression]()
                func literal(_ raw: String) -> Expression {
                    if heredoc { return .literal(.string(unescapeTemplate(raw))) }
                    guard let decoded = try? JSONDecoder().decode(String.self, from: Data(("\"" + raw + "\"").utf8)) else { return .symbolic([]) }
                    return .literal(.string(unescapeTemplate(decoded)))
                }
                for part in parts where part.kind == "template_interpolation" {
                    segments.append(literal(slice(start, Int(ts_node_start_byte(part)))))
                    if let inner = part.children.first(where: { $0.kind == "expression" }) {
                        segments.append(expression(inner, depth: next))
                    }
                    start = Int(ts_node_end_byte(part))
                }
                if start <= end { segments.append(literal(slice(start, end))) }
                if heredoc && text(first) == "<<-" { return .indentedTemplate(segments) }
                return .template(segments)
            }
        default: break
        }
        if ["expression", "binary_operation", "unary_operation", "for_expr", "function_call",
            "template_directive", "string_lit", "quoted_template", "heredoc_template"].contains(node.kind) {
            warn(.unsupportedExpression, node)
        }
        // Operands in operations are sibling nodes in this grammar. Keep each
        // base with its traversal suffix even when the operator is symbolic.
        var children = [Expression]()
        var i = 0
        while i < parts.count {
            let base = parts[i]
            i += 1
            if base.kind == "variable_expr" {
                let start = i
                while i < parts.count && ["get_attr", "index", "splat"].contains(parts[i].kind) { i += 1 }
                children.append(traversal(base, suffix: parts[start..<i], depth: depth))
            } else { children.append(expression(base, depth: next)) }
        }
        return .symbolic(children)
    }

    private mutating func traversal(_ base: TSNode, suffix: ArraySlice<TSNode>, depth: Int) -> Expression {
        var steps = [Expression.Step]()
        for part in suffix {
            switch part.kind {
            case "get_attr": steps.append(.field(String(text(part).dropFirst()).trimmingCharacters(in: .whitespaces)))
            case "index":
                if let index = part.children.first?.children.first {
                    steps.append(.index(expression(index, depth: depth + 1)))
                } else if let n = Double(text(part).dropFirst()) {
                    steps.append(.index(.literal(.number(n))))
                } else { steps.append(.index(.symbolic([]))) }
            case "splat":
                steps.append(.splat)
                for field in part.children.first?.children ?? [] where field.kind == "get_attr" {
                    steps.append(.field(String(text(field).dropFirst())))
                }
            default: return .symbolic([])
            }
        }
        return .traversal(text(base), steps, location(base))
    }

    private func unescapeTemplate(_ text: String) -> String {
        text.replacingOccurrences(of: "$${", with: "${").replacingOccurrences(of: "%%{", with: "%{")
    }
}
