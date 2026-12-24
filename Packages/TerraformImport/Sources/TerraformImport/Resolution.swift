import Foundation

final class Resolution {
    private let scopes: [String: ModuleScope]
    private let evaluator: Evaluator
    private var diagnostics: [TerraformDiagnostic]
    private var instances = [String: [String]]()
    private var edges = [TerraformDependency]()
    private var moduleMembers = [String: [String]]()
    private var addresses = Set<String>()

    init(scopes: [String: ModuleScope], diagnostics: [TerraformDiagnostic]) {
        self.scopes = scopes
        evaluator = Evaluator(scopes)
        self.diagnostics = diagnostics
    }

    func run(fileCount: Int) throws -> TerraformImportResult {
        moduleMembers = scopes.mapValues { _ in [] }
        var work = [(ModuleScope, Block, String, Instance)]()
        var modules = [TerraformModule]()
        for path in scopes.keys.sorted() {
            guard let scope = scopes[path] else { continue }
            var declarations = [TerraformBlock]()
            for block in scope.blocks {
                try Task.checkCancellation()
                if block.kind != "resource" && block.kind != "data" {
                    if !["terraform","provider","module","variable","locals","output"].contains(block.kind) {
                        issue(.unsupportedBlock, block.location)
                    }
                    let sensitive = block.labels.first.map { scope.sensitive.contains((block.kind == "variable" ? "var." : "output.") + $0) } ?? false
                    declarations.append(convert(block, path, Instance(), redact: sensitive) { _, _, _ in })
                    continue
                }
                guard block.labels.count == 2, block.labels.allSatisfy(validIdentifier) else { issue(.invalidAttribute, block.location); continue }
                let base = qualify(path, (block.kind == "data" ? "data." : "") + block.labels.joined(separator: "."))
                guard instances[base] == nil else { issue(.duplicate, block.location); continue }
                var expanded = expand(block, path)
                if expanded.count > 1 && work.count + expanded.count > 100_000 {
                    issue(.expansionLimit, block.location)
                    expanded = [Instance(unresolved: true)]
                }
                instances[base] = expanded.map { base + $0.suffix }
                for instance in expanded {
                    let address = base + instance.suffix
                    var current = scope
                    while let parent = current.parent, let outer = scopes[parent] {
                        moduleMembers[current.path, default: []].append(address)
                        current = outer
                    }
                    addresses.insert(address)
                    work.append((scope, block, address, instance))
                }
            }
            let missingCalls = scope.blocks.filter { $0.kind == "module" }.compactMap { $0.labels.first }.filter { scope.children[$0] == nil }
            modules.append(.init(path: path, unresolvedModuleCalls: missingCalls, declarations: declarations))
        }
        var resources = [TerraformResource]()
        for (scope, block, address, instance) in work {
            try Task.checkCancellation()
            var unresolved = false
            var seen = Set<TerraformDependency>()
            var truncated = false
            func record(_ attr: Attribute, _ name: String, _ result: Evaluation) {
                guard name != "provider", !truncated else { return }
                if result.hasUnresolvedConditional {
                    self.issue(.unresolvedConditional, attr.location)
                }
                if name == "depends_on" {
                    switch result.value {
                    case .list: break
                    default: self.issue(.invalidAttribute, attr.location)
                    }
                }
                func dependency(_ target: String, kind: TerraformDependency.Kind) -> TerraformDependency {
                    TerraformDependency(source: address, target: target, kind: kind, attribute: name,
                                        hasUnresolvedConditional: result.hasUnresolvedConditional, location: attr.location)
                }
                for trace in result.traces {
                    let targets: [String]
                    if trace.kind == .unresolved { targets = [] }
                    else if let family = self.instances[trace.target] ?? self.moduleMembers[trace.target] { targets = family }
                    else { targets = self.addresses.contains(trace.target) ? [trace.target] : [] }
                    if targets.isEmpty {
                        if (self.instances[trace.target] ?? self.moduleMembers[trace.target])?.isEmpty == true && trace.kind != .unresolved { continue }
                        unresolved = true
                        let edge = dependency(trace.target, kind: .unresolved)
                        if seen.insert(edge).inserted { self.edges.append(edge); self.issue(.unresolvedReference, attr.location) }
                    } else {
                        if self.edges.count + targets.count > 1_000_000 {
                            unresolved = true
                            truncated = true
                            self.issue(.expansionLimit, attr.location)
                            self.edges.append(dependency(trace.target, kind: .unresolved))
                            return
                        }
                        for target in targets {
                            let edge = dependency(target, kind: name == "depends_on" ? .explicit : trace.kind)
                            if seen.insert(edge).inserted { self.edges.append(edge) }
                        }
                    }
                }
            }
            let converted = convert(block, scope.path, instance, observe: record)
            var current = scope
            while let parent = current.parent, let outer = scopes[parent] {
                if let explicit = current.call?.attribute("depends_on") {
                    record(explicit, "depends_on", evaluator.evaluate(explicit, in: parent))
                }
                current = outer
            }
            let defaultProvider = String(block.labels[0].prefix { $0 != "_" })
            let provider = resolveProvider(block.attribute("provider")?.expression, defaultName: defaultProvider, scope: scope)
            resources.append(.init(address: address, modulePath: scope.path, type: block.labels[0], name: block.labels[1],
                                   mode: block.kind == "data" ? .data : .managed,
                                   provider: provider.name,
                                   providerAlias: provider.alias, block: converted,
                                   expansionUnresolved: instance.unresolved, hasUnresolvedReferences: unresolved))
        }
        let graph = TerraformDependencyGraph(resources: resources, edges: edges)
        for cycle in graph.cycles() {
            if let first = cycle.first, let resource = graph.resource(at: first) { issue(.circularDependency, resource.block.location) }
        }
        try Task.checkCancellation()
        var seen = Set<TerraformDiagnostic>()
        return .init(fileCount: fileCount, modules: modules, graph: graph, diagnostics: (diagnostics + evaluator.diagnostics).filter { seen.insert($0).inserted })
    }

    private func resolveProvider(_ expression: Expression?, defaultName: String, scope: ModuleScope) -> (name: String, alias: String?) {
        func selection(_ expression: Expression?) -> (String, String?)? {
            guard case .traversal(let root, let steps, _) = expression else { return nil }
            if steps.isEmpty { return (root, nil) }
            if steps.count == 1, case .field(let alias) = steps[0] { return (root, alias) }
            return nil
        }
        var provider = selection(expression) ?? (defaultName, nil)
        var current = scope
        while let parentPath = current.parent, let parent = scopes[parentPath] {
            let key = [provider.0, provider.1].compactMap { $0 }.joined(separator: ".")
            if case .object(let mappings) = current.call?.attribute("providers")?.expression,
               let mapping = mappings.first(where: { $0.0 == key }), let mapped = selection(mapping.1) {
                provider = mapped
            }
            current = parent
        }
        return provider
    }

    private func validIdentifier(_ s: String) -> Bool {
        guard let first = s.first, first.isLetter || first == "_" else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private func issue(_ code: TerraformDiagnostic.Code, _ location: TerraformLocation) {
        diagnostics.append(.init(severity: [.invalidAttribute, .duplicate, .circularDependency].contains(code) ? .error : .warning, code: code, location: location))
    }

    private func expand(_ block: Block, _ path: String) -> [Instance] {
        guard let attr = block.attribute("count") ?? block.attribute("for_each") else { return [Instance()] }
        let value = evaluator.evaluate(attr, in: path).value
        func fallback(_ code: TerraformDiagnostic.Code) -> [Instance] {
            issue(code, attr.location)
            return [Instance(unresolved: true)]
        }
        if value == .unknown || value == .sensitive { return fallback(.unresolvedExpansion) }
        if attr.name == "count" {
            guard block.attribute("for_each") == nil, case .number(let n) = value, n >= 0, n.rounded() == n else { return fallback(.invalidAttribute) }
            guard n <= 1024 else { return fallback(.expansionLimit) }
            return (0..<Int(n)).map { Instance(suffix: "[\($0)]", bindings: ["count.index": .number(Double($0))]) }
        }
        let map: [String: TerraformValue]
        switch value {
        case .object(let dict): map = dict
        case .stringSet(let strings): map = Dictionary(uniqueKeysWithValues: strings.map { ($0, .string($0)) })
        default: return fallback(.invalidAttribute)
        }
        guard map.count <= 1024 else { return fallback(.expansionLimit) }
        return map.keys.sorted().map { key in
            Instance(suffix: instanceKey(key), bindings: ["each.key": .string(key), "each.value": map[key] ?? .unknown])
        }
    }

    private func convert(_ block: Block, _ path: String, _ instance: Instance, prefix: String = "", redact: Bool = false,
                         observe: (Attribute, String, Evaluation) -> Void) -> TerraformBlock {
        var attrs = [String: TerraformAttribute]()
        for attr in block.attributes {
            let result = evaluator.evaluate(attr, in: path, instance: instance)
            let childPath = block.kind == "module" ? block.labels.first.flatMap { scopes[path]?.children[$0] } : nil
            let sensitiveInput = childPath.flatMap { scopes[$0]?.sensitive.contains("var." + attr.name) } == true
            let hideValue = sensitiveInput || (redact && ["default", "value"].contains(attr.name))
            let value: TerraformValue = hideValue ? .sensitive : result.value
            attrs[attr.name] = .init(value: value, location: attr.location, expression: attr.syntax,
                                     references: result.references, usesInstanceKey: result.usesInstanceKey)
            observe(attr, prefix + attr.name, result)
        }
        let nested = block.blocks.map { convert($0, path, instance, prefix: prefix + $0.kind + ".", redact: redact, observe: observe) }
        return .init(kind: block.kind, labels: block.labels, location: block.location, attributes: attrs, blocks: nested)
    }
}
