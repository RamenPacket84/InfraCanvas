import Foundation
import TerraformImport

struct TerraformRelationships {
    let graph: TerraformDependencyGraph
    private var explicit = [String: Set<String>]()
    private var main = [String: Set<String>]()
    private var routes = [String: Set<String>]()
    private var uncertainAssociations = Set<String>()
    private var incompleteGroups = Set<String>()
    private var groupMembers = [String: Set<String>]()

    init(_ graph: TerraformDependencyGraph) throws {
        self.graph = graph
        for r in graph.resources where r.mode == .managed {
            try Task.checkCancellation()
            let id = r.address
            switch r.type {
            case "aws_db_subnet_group", "aws_elasticache_subnet_group":
                let members = targets(id, ["subnet_ids"], ["aws_subnet"])
                groupMembers[id] = members
                if incomplete(r.block, count: members.count) { incompleteGroups.insert(id) }
            case "aws_route_table_association", "aws_main_route_table_association":
                // A possible override also prevents assuming the inherited main table.
                for edge in graph.dependencies(of: id) where edge.attribute == "subnet_id" || edge.attribute == "vpc_id" {
                    if edge.hasUnresolvedConditional || r.expansionUnresolved {
                        uncertainAssociations.insert(edge.target)
                    }
                }
                let tables = targets(id, ["route_table_id"], ["aws_route_table", "aws_default_route_table"])
                for subnet in targets(id, ["subnet_id"], ["aws_subnet"]) {
                    explicit[subnet, default: []].formUnion(tables)
                }
                for vpc in targets(id, ["vpc_id"], ["aws_vpc"]) {
                    main[vpc, default: []].formUnion(tables)
                }
            case "aws_default_route_table", "aws_route_table":
                for vpc in targets(id, ["default_route_table_id"], ["aws_vpc"]) {
                    main[vpc, default: []].insert(id)
                }
                let byLocation = Dictionary(grouping: evidence(id), by: \.location)
                for block in r.block.blocks where block.kind == "route" {
                    recordRoute(block, dependencies: byLocation, table: id)
                }
            case "aws_route":
                for table in targets(id, ["route_table_id"], ["aws_route_table", "aws_default_route_table"]) {
                    recordRoute(r.block, dependencies: Dictionary(grouping: evidence(id), by: \.location), table: table)
                }
            default: break
            }
        }
    }

    private mutating func recordRoute(_ block: TerraformBlock,
                                      dependencies: [TerraformLocation: [TerraformDependency]], table: String) {
        let isDefault = ["cidr_block","ipv6_cidr_block","destination_cidr_block","destination_ipv6_cidr_block"].contains {
            let value = block.attributes[$0]?.value
            return value == .string("0.0.0.0/0") || value == .string("::/0")
        }
        guard isDefault else { return }
        for (key, type, classification) in [("gateway_id", "aws_internet_gateway", "Public"),
                                            ("nat_gateway_id", "aws_nat_gateway", "Private")] {
            guard let location = block.attributes[key]?.location,
                  let refs = dependencies[location], !refs.isEmpty,
                  refs.allSatisfy({ edge in
                      guard edge.kind != .unresolved, let resource = graph.resource(at: edge.target) else { return false }
                      return resource.mode == .managed && resource.type == type
                  }) else { continue }
            routes[table, default: []].insert(classification)
        }
    }

    // Dependency View consumes the full graph. Physical placement, classification
    // and service links require resolved choices and concrete resource instances.
    private func evidence(_ id: String, attributes: Set<String>? = nil) -> [TerraformDependency] {
        guard graph.resource(at: id)?.expansionUnresolved == false else { return [] }
        return graph.dependencies(of: id).filter {
            !$0.hasUnresolvedConditional && $0.kind != .explicit &&
                (attributes?.contains($0.attribute) ?? true) &&
                graph.resource(at: $0.target)?.expansionUnresolved != true
        }
    }

    func targets(_ id: String, _ attributes: Set<String>, _ types: Set<String> = []) -> Set<String> {
        Set(evidence(id, attributes: attributes).compactMap { edge in
            guard edge.kind != .unresolved,
                  let target = graph.resource(at: edge.target), target.mode == .managed,
                  types.isEmpty || types.contains(target.type) else { return nil }
            return target.address
        })
    }

    func vpc(_ id: String) -> String? {
        targets(id, ["vpc_id", "default_route_table_id"], ["aws_vpc"]).only
    }

    func subnetInfo(_ id: String) -> (classification: String?, table: String?, inherited: Bool) {
        let inherited = explicit[id] == nil
        guard !uncertainAssociations.contains(id) else { return (nil, nil, false) }
        let table = (explicit[id] ?? vpc(id).flatMap { uncertainAssociations.contains($0) ? nil : main[$0] })?.only
        return (table.flatMap { routes[$0]?.only }, table, inherited)
    }

    // A partial list (e.g. one local subnet plus an external ID) cannot
    // establish a single-subnet placement, even with just one graph edge.
    private func incomplete(_ block: TerraformBlock, count: Int) -> Bool {
        for key in ["subnet_ids", "subnets", "vpc_zone_identifier"] {
            if case let .list(values) = block.attributes[key]?.value, values.count > count { return true }
        }
        return false
    }

    func subnets(_ r: TerraformResource) -> Set<String> {
        guard r.mode == .managed, !["aws_vpc","aws_subnet","aws_s3_bucket","aws_dynamodb_table",
            "aws_route53_record","aws_cloudfront_distribution","aws_network_acl"].contains(r.type) else { return [] }
        var ids = targets(r.address, ["subnet_id","subnet_ids","subnets","vpc_zone_identifier",
            "network_configuration.subnets","vpc_config.subnet_ids","subnet_mapping.subnet_id"], ["aws_subnet"])
        for group in targets(r.address, ["db_subnet_group_name","subnet_group_name"]) {
            if incompleteGroups.contains(group) { return [] }
            if let members = groupMembers[group] { ids.formUnion(members) }
        }
        guard !ids.isEmpty else { return [] }
        if incomplete(r.block, count: ids.count) ||
            r.block.blocks.contains(where: { incomplete($0, count: ids.count) }) ||
            r.block.blocks.filter({ $0.kind == "subnet_mapping" }).count > ids.count ||
            graph.dependencies(of: r.address).contains(where: {
                ($0.kind == .unresolved || $0.hasUnresolvedConditional) && ($0.attribute.contains("subnet") || $0.attribute == "vpc_zone_identifier")
            }) { return [] }
        return ids
    }

    func edges(nodes: [String: DiagramNode], supporting: Set<String>, shared: [String: Set<String>], options: TerraformDiagramOptions) throws -> [DiagramEdge] {
        struct Pair: Hashable { let source: String; let target: String }
        var seen = Set<Pair>()
        var result = [DiagramEdge]()
        func connect(_ a: String, _ b: String, _ label: String, traffic: Bool = false, directed: Bool = false) {
            guard traffic || directed || options.showAssociations else { return }
            guard a != b, let start = nodes[a], let end = nodes[b],
                  seen.insert(Pair(source: a, target: b)).inserted else { return }
            result.append(DiagramEdge(sourceNodeID: start.id, targetNodeID: end.id, label: label,
                showsLabel: label == "Ingress permission" || label == "Egress permission", endArrow: traffic ? .filled : directed ? .open : ConnectorArrowStyle.none,
                // Dense dependency views include edges to enclosing zones.
                // Avoid an orthogonal obstacle search for each reference.
                style: directed ? .straight : .orthogonal, kind: traffic ? .generic : .dependency))
        }
        for r in graph.resources {
            try Task.checkCancellation()
            let id = r.address
            if options.mode == .dependency {
                for edge in graph.dependencies(of: id) where edge.kind != .unresolved {
                    connect(id, edge.target, "Depends on", directed: true)
                }
                continue
            }
            guard r.mode == .managed else { continue }
            if options.groupBySubnet {
                if r.type == "aws_subnet", let table = subnetInfo(id).table {
                    connect(table, id, "Route table association")
                }
                if let members = shared[id], members.count == 2 {
                    let label = ["aws_db_instance", "aws_rds_cluster"].contains(r.type)
                        ? "DB subnet group" : "Subnet association"
                    for member in members.sorted() { connect(id, member, label) }
                }
            }
            if r.type == "aws_vpc_peering_connection" {
                for vpc in targets(id, ["vpc_id", "peer_vpc_id"], ["aws_vpc"]).sorted() {
                    connect(id, vpc, "Peering")
                }
            }
            if r.type == "aws_route", nodes[id] == nil,
               let table = targets(id, ["route_table_id"], ["aws_route_table", "aws_default_route_table"]).only {
                for gateway in targets(id, ["gateway_id", "nat_gateway_id"], ["aws_internet_gateway", "aws_nat_gateway", "aws_vpn_gateway"]) {
                    connect(table, gateway, "Route")
                }
            } else if r.type == "aws_lb_listener" {
                let lb = targets(id, ["load_balancer_arn"], ["aws_lb","aws_alb"]).only
                if let lb {
                    for action in r.block.blocks where action.kind == "default_action" && action.attributes["type"]?.value == .string("forward") {
                        let locations = Set(([action] + action.blocks.flatMap(\.blocks)).compactMap {
                            ($0.attributes["target_group_arn"] ?? $0.attributes["arn"])?.location
                        })
                        for e in evidence(id) where e.kind != .unresolved && locations.contains(e.location) && graph.resource(at: e.target)?.type == "aws_lb_target_group" {
                            connect(lb, e.target, "Forwards", traffic: true)
                        }
                    }
                }
            } else if r.type == "aws_lb_target_group_attachment",
                      let group = targets(id, ["target_group_arn"], ["aws_lb_target_group"]).only,
                      let target = targets(id, ["target_id"]).only {
                connect(group, target, "Target", traffic: true)
            }
            for e in evidence(id) where e.kind != .unresolved {
                guard let target = graph.resource(at: e.target) else { continue }
                switch (r.type, e.attribute) {
                case ("aws_security_group", "ingress.security_groups"), ("aws_security_group", "egress.security_groups"):
                    if target.type == "aws_security_group" {
                        connect(id, e.target, e.attribute.hasPrefix("ingress") ? "Ingress permission" : "Egress permission")
                    }
                case ("aws_route53_record","alias.name"), ("aws_route53_record","records"):
                    connect(id, e.target, "DNS")
                case ("aws_cloudfront_distribution","origin.domain_name"):
                    connect(id, e.target, "Origin", traffic: true)
                case ("aws_ecs_service","load_balancer.target_group_arn"), ("aws_autoscaling_group","target_group_arns"):
                    if target.type == "aws_lb_target_group" { connect(e.target, id, "Target", traffic: true) }
                case ("aws_route_table","route.gateway_id"), ("aws_route_table","route.nat_gateway_id"),
                     ("aws_default_route_table","route.gateway_id"), ("aws_default_route_table","route.nat_gateway_id"),
                     ("aws_nat_gateway","allocation_id"), ("aws_eip","instance"), ("aws_ecs_service","cluster"),
                     ("aws_eks_node_group","cluster_name"), ("aws_autoscaling_group","launch_template.id"):
                    connect(id, e.target, "Association")
                default:
                    if target.type == "aws_security_group" && e.attribute.contains("security_group") {
                        connect(id, e.target, "Security group")
                    } else if supporting.contains(id) {
                        connect(id, e.target, "Association")
                    } else if target.type.hasPrefix("aws_iam_") || target.mode == .data {
                        connect(id, e.target, "Reference")
                    }
                }
            }
        }
        return result
    }
}

extension Set where Element == String {
    var only: String? { count == 1 ? first : nil }
}
