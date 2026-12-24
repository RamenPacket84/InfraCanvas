import Foundation

struct ModuleScope {
    let path: String
    let parent: String?
    let call: Block?
    var blocks: [Block]
    var bindings = [String: Attribute]()
    var variables = Set<String>()
    var sensitive = Set<String>()
    var children = [String: String]()
}

struct Trace: Hashable {
    var target: String
    var kind: TerraformDependency.Kind
    let location: TerraformLocation
}

struct Evaluation {
    var value: TerraformValue
    var traces = [Trace]()
    var references = [String]()
    var usesInstanceKey = false
    var hasUnresolvedConditional = false

    mutating func absorb(_ other: Self) {
        traces += other.traces
        references += other.references
        usesInstanceKey = usesInstanceKey || other.usesInstanceKey
        hasUnresolvedConditional = hasUnresolvedConditional || other.hasUnresolvedConditional
        if other.value == .sensitive { value = .sensitive }
    }
}

struct Instance {
    var suffix = ""
    var bindings = [String: TerraformValue]()
    var unresolved = false
}

func qualify(_ path: String, _ name: String) -> String { path.isEmpty ? name : path + "." + name }

func instanceKey(_ key: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    return "[" + String(decoding: (try? encoder.encode(key)) ?? Data(), as: UTF8.self) + "]"
}

final class Evaluator {
    let scopes: [String: ModuleScope]
    var diagnostics = [TerraformDiagnostic]()
    private var cache = [String: Evaluation]()
    private var visiting = Set<String>()
    private var steps = 0
    private var limited = false

    init(_ scopes: [String: ModuleScope]) { self.scopes = scopes }

    func evaluate(_ attr: Attribute, in path: String, instance: Instance = Instance()) -> Evaluation {
        steps = 0
        limited = false
        let result = eval(attr.expression, path, instance, 0)
        if limited { diagnostics.append(.init(severity: .warning, code: .evaluationLimit, location: attr.location)) }
        return result
    }

    private func eval(_ expr: Expression, _ path: String, _ instance: Instance, _ depth: Int) -> Evaluation {
        steps += 1
        guard depth < 96, steps <= 100_000, !Task.isCancelled else {
            limited = true
            return Evaluation(value: .unknown)
        }
        func child(_ e: Expression) -> Evaluation { eval(e, path, instance, depth + 1) }
        switch expr {
        case .literal(let v): return Evaluation(value: v)
        case .stringSet(let e):
            var result = child(e)
            if case .list(let values) = result.value {
                let strings = values.compactMap { if case .string(let s) = $0 { return s }; return nil }
                result.value = strings.count == values.count ? .stringSet(Set(strings)) : .unknown
            } else if result.value != .sensitive { result.value = .unknown }
            return result
        case .tuple(let items), .symbolic(let items), .template(let items), .indentedTemplate(let items):
            var result = Evaluation(value: .unknown)
            let values = items.map { item in
                let v = child(item)
                result.absorb(v)
                return v.value
            }
            if result.value == .sensitive { return result }
            switch expr {
            case .tuple: result.value = .list(values)
            case .template, .indentedTemplate:
                let strings = values.compactMap(\.scalarText)
                if strings.count == values.count {
                    guard strings.reduce(0, { $0 + $1.utf8.count }) <= 1_048_576 else {
                        limited = true
                        return result
                    }
                    var s = strings.joined()
                    if case .indentedTemplate = expr {
                        let lines = s.components(separatedBy: "\n")
                        let indent = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { $0.prefix(while: { $0 == " " || $0 == "\t" }).count }.min() ?? 0
                        s = lines.map { String($0.dropFirst(min(indent, $0.prefix(while: { $0.isWhitespace }).count))) }.joined(separator: "\n")
                    }
                    result.value = .string(s)
                }
            default: break
            }
            return result
        case .object(let entries):
            var result = Evaluation(value: .unknown)
            var dict = [String: TerraformValue]()
            for (key, e) in entries {
                let v = child(e)
                dict[key] = v.value
                result.absorb(v)
            }
            if result.value != .sensitive { result.value = .object(dict) }
            return result
        case .conditional(let condition, let yes, let no):
            var result = child(condition)
            if case .bool(let b) = result.value {
                let selected = child(b ? yes : no)
                result.value = selected.value
                result.absorb(selected)
            } else {
                if result.value != .sensitive { result.value = .unknown }
                // Keep both branches for dependency analysis, even through cached locals
                // and module outputs. Neither branch establishes a concrete endpoint.
                result.hasUnresolvedConditional = true
                result.absorb(child(yes))
                result.absorb(child(no))
            }
            return result
        case .traversal(let root, let steps, let loc):
            var fields = [TerraformValue]()
            var result = Evaluation(value: .unknown)
            for step in steps {
                switch step {
                case .field(let name): fields.append(.string(name))
                case .index(let e):
                    let index = child(e)
                    fields.append(index.value)
                    result.absorb(index)
                case .splat: fields.append(.unknown)
                }
            }
            let names = fields.prefix { if case .string = $0 { return true }; return false }.compactMap(\.scalarText)
            let reference = ([root] + steps.prefix { if case .field = $0 { return true }; return false }.compactMap { if case .field(let s) = $0 { return s }; return nil }).joined(separator: ".")
            result.references.append(reference)
            func unresolved() -> Evaluation {
                result.traces.append(.init(target: qualify(path, reference), kind: .unresolved, location: loc))
                return result
            }
            guard let scope = scopes[path] else { return unresolved() }
            var consumed = 1
            var resolved: Evaluation
            if root == "count" || root == "each" {
                guard let name = names.first, let v = instance.bindings[root + "." + name] else { return unresolved() }
                resolved = Evaluation(value: v)
            } else if root == "var" || root == "local" || root == "module" {
                guard let name = names.first else { return unresolved() }
                var key = root + "." + name
                var owner = scope
                var binding: Attribute?
                var kind: TerraformDependency.Kind?
                if root == "module" {
                    guard let childPath = scope.children[name], let sub = scopes[childPath] else { return unresolved() }
                    if steps.count == 1 {
                        result.traces.append(.init(target: childPath, kind: .attribute, location: loc))
                        return result
                    }
                    guard names.count >= 2 else { return unresolved() }
                    owner = sub
                    key = "output." + names[1]
                    consumed = 2
                    kind = .moduleOutput
                } else if root == "var", let input = scope.call?.attribute(name), let parent = scope.parent, let outer = scopes[parent] {
                    binding = input
                    owner = outer
                    kind = .moduleInput
                }
                let cacheKey = qualify(path, key) + ":" + root + ":" + name
                if let cached = cache[cacheKey] { resolved = cached }
                else {
                    guard visiting.insert(cacheKey).inserted else {
                        diagnostics.append(.init(severity: .error, code: .circularDependency, location: loc))
                        return unresolved()
                    }
                    defer { visiting.remove(cacheKey) }
                    if let attr = binding ?? owner.bindings[key] {
                        resolved = eval(attr.expression, owner.path, Instance(), depth + 1)
                    } else if root == "var", scope.variables.contains(name) {
                        resolved = Evaluation(value: scope.sensitive.contains(key) ? .sensitive : .unknown)
                    } else { return unresolved() }
                    if scope.sensitive.contains(key) || owner.sensitive.contains(key) { resolved.value = .sensitive }
                    if let kind {
                        for i in resolved.traces.indices where resolved.traces[i].kind != .unresolved { resolved.traces[i].kind = kind }
                    }
                    // Deduplicate transitive provenance before memoizing shared locals.
                    var seen = Set<Trace>()
                    resolved.traces = resolved.traces.filter { seen.insert($0).inserted }
                    resolved.references = Array(Set(resolved.references)).sorted()
                    if !limited { cache[cacheKey] = resolved }
                }
            } else {
                let isData = root == "data"
                consumed = isData ? 2 : 1
                guard names.count >= consumed else { return unresolved() }
                var target = qualify(path, ([root] + names.prefix(consumed)).joined(separator: "."))
                if steps.count > consumed, case .index = steps[consumed] {
                    switch fields[consumed] {
                    case .number(let n): if let i = Int(exactly: n) { target += "[\(i)]" }
                    case .string(let s): target += instanceKey(s)
                    default: break
                    }
                }
                result.traces.append(.init(target: target, kind: isData ? .dataSource : .attribute, location: loc))
                return result
            }
            for field in fields.dropFirst(consumed) {
                switch (resolved.value, field) {
                case (.list(let values), .number(let n)):
                    if let index = Int(exactly: n), values.indices.contains(index) { resolved.value = values[index] }
                    else {
                        diagnostics.append(.init(severity: .warning, code: .invalidAttribute, location: loc))
                        resolved.value = .unknown
                    }
                case (.object(let dict), .string(let key)):
                    if dict[key] == nil { diagnostics.append(.init(severity: .warning, code: .invalidAttribute, location: loc)) }
                    resolved.value = dict[key] ?? .unknown
                case (.sensitive, _): break
                default: resolved.value = .unknown
                }
            }
            // In a string set each.value is each.key. The same alias can come
            // from a map projection or bracket traversal. Track it before a
            // template, conditional or object can obscure its origin.
            if root == "each", let key = instance.bindings["each.key"] {
                if case let .object(values) = resolved.value {
                    result.usesInstanceKey = result.usesInstanceKey || values.values.contains(key)
                } else if resolved.value == key {
                    result.usesInstanceKey = true
                }
            }
            if result.value != .sensitive { result.value = resolved.value }
            result.absorb(resolved)
            return result
        }
    }
}

extension TerraformValue {
    var scalarText: String? {
        switch self {
        case .string(let s): s
        case .number(let n): Int(exactly: n).map(String.init) ?? String(n)
        case .bool(let b): String(b)
        default: nil
        }
    }
}
