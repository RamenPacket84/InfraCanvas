import Foundation
import TerraformImport

struct TerraformDiagramOptions: Sendable, Equatable {
    enum Mode: Sendable, Hashable { case architecture, dependency }
    var mode: Mode = .architecture
    var includeIAM = false
    var includeDataSources = false
    var includeSecurityGroups = false
    var includeSupportingResources: Bool? = nil
    var groupByVPC = true
    var groupBySubnet = true
    var automaticallyArrange = true
    var includeSubtitles = true
    var showAssociations = true
}

struct TerraformDiagramResult: Sendable {
    let board: Board
    // Private import context. Serialize only the board.
    let nodeIDs: [String: UUID]
    let parents: [String: String]
    let filtered: Set<String>
    let collapsed: Set<String>
    let unmapped: Set<String>
}

enum TerraformDiagramBuilder {
    static func build(_ input: TerraformImportResult, options: TerraformDiagramOptions = .init(),
                      mappers: [any TerraformResourceMapper] = [AWSResourceMapper()]) throws -> TerraformDiagramResult {
        let graph = input.graph
        let relationships = try TerraformRelationships(graph)
        var regions = [String: String]()
        for module in input.modules {
            for block in module.declarations where block.kind == "provider" {
                guard let provider = block.labels.first, let region = TerraformDisplay.region(in: block) else { continue }
                var key = module.path + ":" + provider
                if let alias = block.attributes["alias"] {
                    guard case let .string(value) = alias.value else { continue }
                    key += "." + value
                }
                regions[key] = region
            }
        }

        var nodes = [String: DiagramNode]()
        var tiers = [String: TerraformMapping.Tier]()
        var parents = [String: String]()
        var filtered = Set<String>(), collapsed = Set<String>(), unmapped = Set<String>()
        var configured = Set<String>()
        var availability = [String: String]()
        var roles = [String: Set<TerraformMapping.Tier>]()
        var shared = [String: Set<String>]()
        var subnetTiers = [String: TerraformMapping.Tier]()
        var subnetVPC = [String: String]()
        for r in graph.resources where r.type == "aws_subnet" && r.mode == .managed {
            subnetVPC[r.address] = relationships.vpc(r.address)
        }
        var visibleSupport = Set<String>()
        let supporting = options.includeSupportingResources ?? (options.mode == .dependency)
        for r in graph.resources {
            try Task.checkCancellation()
            let id = r.address
            let mapping = mappers.lazy.compactMap { $0.mapping(for: r) }.first
            if mapping == nil { unmapped.insert(id) }
            if (r.mode == .data && !options.includeDataSources) ||
                (r.type.hasPrefix("aws_iam_") && !options.includeIAM) ||
                (r.type == "aws_security_group" && !options.includeSecurityGroups) {
                filtered.insert(id)
                continue
            }
            if mapping?.supporting == true && !supporting {
                collapsed.insert(id)
                continue
            }
            if mapping?.supporting == true { visibleSupport.insert(id) }
            let subnet = r.type == "aws_subnet" && r.mode == .managed
            let vpc = r.type == "aws_vpc" && r.mode == .managed
            let info = subnet ? relationships.subnetInfo(id) : nil
            let provider = r.provider + (r.providerAlias.map { "." + $0 } ?? "")
            var node = TerraformDisplay.node(r, mapping: mapping,
                zone: (subnet && options.groupBySubnet) || (vpc && options.groupByVPC),
                classification: info?.classification, region: regions[r.modulePath + ":" + provider],
                configured: &configured, options: options)
            if subnet, node.shape == .container {
                availability[id] = node.metadata.first { $0.key == "Availability Zone" }?.value
            }
            if let info, let table = info.table, let resource = graph.resource(at: table) {
                node.metadata.append(.init(key: info.inherited ? "Main route table" : "Explicit route table",
                                           value: resource.displayMetadata["name"] ?? ""))
            }
            let tier = mapping?.tier ?? .compute
            tiers[id] = tier
            if !vpc && r.mode == .managed && r.type != "aws_vpc_peering_connection" {
                let members = relationships.subnets(r)
                for member in members where mapping?.supporting != true {
                    subnetTiers[member] = min(subnetTiers[member] ?? tier, tier)
                    if mapping != nil && (tier == .compute || tier == .data) {
                        roles[member, default: []].insert(tier)
                    }
                }
                if members.count > 1 && mapping?.supporting == false {
                    shared[id] = members
                    // Native routing ignores background containers as obstacles.
                    // A third vertical link would pass through a nearer header.
                    if members.count > 2 && options.mode == .architecture && options.includeSubtitles {
                        node.subtitle += " · \(members.count) subnets"
                    }
                }
                if ["aws_db_instance", "aws_rds_cluster"].contains(r.type),
                   let group = relationships.targets(id, ["db_subnet_group_name"], ["aws_db_subnet_group"]).only {
                    node.metadata.append(.init(key: "DB subnet group", value: TerraformDisplay.addressKey(group)))
                }
                if !members.isEmpty {
                    let names = members.sorted().compactMap { member -> String? in
                        guard let subnet = graph.resource(at: member) else { return nil }
                        let cidr = TerraformDisplay.cidr(in: subnet.block)
                        return [subnet.displayMetadata["name"], cidr].compactMap { $0 }.joined(separator: " ")
                    }
                    node.metadata.append(.init(key: "Subnets", value: names.joined(separator: ", ")))
                }
                if options.groupBySubnet, let member = members.only {
                    parents[id] = member
                } else if options.groupByVPC {
                    var networks = Set(members.compactMap { subnetVPC[$0] })
                    if let direct = relationships.vpc(id) { networks.insert(direct) }
                    if members.allSatisfy({ subnetVPC[$0] != nil }) { parents[id] = networks.only }
                }
            }
            nodes[id] = node
        }
        for (id, tier) in subnetTiers { tiers[id] = tier }
        for (id, evidence) in roles where evidence.count == 1 {
            guard var zone = nodes[id] else { continue }
            let database = evidence.contains(.data)
            let role = database ? "Database" : "Application"
            if zone.tint == .gray { zone.tint = database ? .orange : .purple }
            zone.metadata.append(.init(key: "Tier", value: role))
            if zone.subtitle.hasPrefix("Subnet") {
                zone.subtitle = (database ? "DB " : "App ") + zone.subtitle
            }
            nodes[id] = zone
        }
        TerraformDisplay.finishNames(&nodes, configured: configured)
        let edges = try relationships.edges(nodes: nodes, supporting: visibleSupport, shared: shared, options: options)
        let ordered = try TerraformLayout.arrange(nodes: nodes, tiers: tiers, parents: parents, availability: availability,
                                                 shared: shared, edges: edges, options: options)
        return .init(board: Board(name: "Terraform", nodes: ordered, edges: edges), nodeIDs: nodes.mapValues(\.id),
                     parents: parents, filtered: filtered, collapsed: collapsed, unmapped: unmapped)
    }
}
