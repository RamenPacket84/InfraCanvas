import Foundation

/// Edges run from the consumer to its prerequisite.
public struct TerraformDependencyGraph: Sendable {
    public let resources: [TerraformResource]
    public let edges: [TerraformDependency]
    private let byAddress: [String: TerraformResource]
    private let outgoing: [String: [TerraformDependency]]
    private let incoming: [String: [TerraformDependency]]

    init(resources: [TerraformResource], edges: [TerraformDependency]) {
        self.resources = resources.sorted { $0.address < $1.address }
        self.edges = edges
        byAddress = Dictionary(uniqueKeysWithValues: resources.map { ($0.address, $0) })
        outgoing = Dictionary(grouping: edges, by: \.source)
        incoming = Dictionary(grouping: edges, by: \.target)
    }

    public func resource(at address: String) -> TerraformResource? { byAddress[address] }
    public func dependencies(of address: String) -> [TerraformDependency] { outgoing[address] ?? [] }
    public func dependents(of address: String) -> [TerraformDependency] { incoming[address] ?? [] }
    public var unresolved: [TerraformDependency] { edges.filter { $0.kind == .unresolved } }
    public var roots: [TerraformResource] { resources.filter { dependencies(of: $0.address).isEmpty } }

    /// Stable prerequisite-first order; excludes consumers blocked by cycles or unresolved edges.
    public func dependencyOrder() -> [String] {
        var remaining = outgoing.mapValues(\.count)
        var queue = roots.map(\.address)
        var index = 0
        while index < queue.count {
            for edge in dependents(of: queue[index]) where edge.kind != .unresolved {
                remaining[edge.source, default: 0] -= 1
                if remaining[edge.source] == 0 { queue.append(edge.source) }
            }
            index += 1
        }
        return queue
    }

    /// Iterative strongly connected components; reports self-loops too.
    public func cycles() -> [[String]] {
        var visited = Set<String>()
        var finish = [String]()
        for resource in resources {
            var stack = [(resource.address, false)]
            while let (address, exiting) = stack.popLast() {
                if exiting { finish.append(address); continue }
                guard visited.insert(address).inserted else { continue }
                stack.append((address, true))
                for edge in dependencies(of: address) where edge.kind != .unresolved {
                    stack.append((edge.target, false))
                }
            }
        }
        visited.removeAll()
        var result = [[String]]()
        for address in finish.reversed() where !visited.contains(address) {
            var component = [String]()
            var stack = [address]
            while let next = stack.popLast() {
                guard visited.insert(next).inserted else { continue }
                component.append(next)
                stack += dependents(of: next).filter { $0.kind != .unresolved }.map(\.source)
            }
            if component.count > 1 || dependencies(of: address).contains(where: { $0.target == address && $0.kind != .unresolved }) {
                result.append(component.sorted())
            }
        }
        return result.sorted { $0[0] < $1[0] }
    }
}
