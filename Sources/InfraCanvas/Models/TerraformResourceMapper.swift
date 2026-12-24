import AppKit
import CryptoKit
import TerraformImport

struct TerraformMapping {
    enum Tier: Int, Comparable {
        case edge, gateway, loadBalancer, target, compute, data, operations
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }
    let template: String
    let description: String
    let tier: Tier
    var supporting = false
}

protocol TerraformResourceMapper {
    func mapping(for resource: TerraformResource) -> TerraformMapping?
}

struct AWSResourceMapper: TerraformResourceMapper {
    func mapping(for resource: TerraformResource) -> TerraformMapping? {
        Self.catalog[resource.type]
    }

    static let catalog: [String: TerraformMapping] = {
        var result = [String: TerraformMapping]()
        func add(_ type: String, _ template: String, _ description: String,
                 _ tier: TerraformMapping.Tier, supporting: Bool = false) {
            result["aws_" + type] = .init(template: template, description: description, tier: tier, supporting: supporting)
        }
        add("vpc", "Zone / Container", "VPC", .compute)
        add("subnet", "Zone / Container", "Subnet", .compute)
        add("internet_gateway", "Gateway", "Internet Gateway", .gateway)
        add("nat_gateway", "NAT", "NAT Gateway", .gateway)
        add("route_table", "Router", "Route Table", .gateway)
        add("route_table_association", "Integration", "Route Table Association", .gateway, supporting: true)
        add("main_route_table_association", "Integration", "Main Route Table Association", .gateway, supporting: true)
        add("default_route_table", "Router", "Default Route Table", .gateway)
        add("route", "Packet Flow", "Route", .gateway, supporting: true)
        add("security_group", "Firewall", "Security Group", .operations)
        add("network_acl", "Firewall Rule", "Network ACL", .operations)
        add("vpc_peering_connection", "Peering", "VPC Peering", .gateway)
        add("eip", "Network", "Elastic IP", .edge)
        add("vpn_gateway", "VPN", "VPN Gateway", .gateway)
        add("vpc_endpoint", "Port", "VPC Endpoint", .gateway)
        add("instance", "Server", "EC2", .compute)
        add("launch_template", "Provisioning", "Launch Template", .compute)
        add("autoscaling_group", "Resource Group", "Auto Scaling Group", .compute)
        add("lambda_function", "Function", "Lambda", .compute)
        add("ecs_cluster", "Container Host", "ECS Cluster", .compute)
        add("ecs_service", "Container", "ECS Service", .compute)
        add("eks_cluster", "Cloud Platform", "EKS Cluster", .compute)
        add("eks_node_group", "Container Host", "EKS Node Group", .compute)
        add("lb", "Load Balancer", "Load Balancer", .loadBalancer)
        add("alb", "Load Balancer", "Application Load Balancer", .loadBalancer)
        add("lb_listener", "Port", "Listener", .loadBalancer, supporting: true)
        add("lb_target_group", "Resource Group", "Target Group", .target)
        add("lb_target_group_attachment", "Integration", "Target Attachment", .target, supporting: true)
        add("s3_bucket", "Object Storage", "S3", .data)
        add("db_instance", "Database", "RDS", .data)
        add("rds_cluster", "Cloud Database", "RDS Cluster", .data)
        add("db_subnet_group", "Subnet", "DB Subnet Group", .data, supporting: true)
        add("dynamodb_table", "Cloud Database", "DynamoDB", .data)
        add("elasticache_cluster", "Cache", "ElastiCache", .data)
        add("elasticache_replication_group", "Cache", "ElastiCache Cluster", .data)
        add("elasticache_subnet_group", "Subnet", "Cache Subnet Group", .data, supporting: true)
        add("efs_file_system", "File Store", "EFS", .data)
        add("ebs_volume", "External Drive", "EBS", .data)
        add("route53_record", "DNS", "Route 53", .edge)
        add("cloudfront_distribution", "CDN", "CloudFront", .gateway)
        add("sqs_queue", "Message Queue", "SQS", .data)
        add("sns_topic", "Notification", "SNS", .data)
        add("api_gateway_rest_api", "API", "REST API", .gateway)
        add("apigatewayv2_api", "API", "API Gateway", .gateway)
        add("iam_role", "Role", "IAM Role", .operations)
        add("iam_policy", "Cloud Policy", "IAM Policy", .operations)
        add("cloudwatch_log_group", "Log Stream", "CloudWatch Logs", .operations)
        add("secretsmanager_secret", "Secret Vault", "Secrets Manager", .operations)
        add("kms_key", "Encryption", "KMS Key", .operations)
        return result
    }()
}

// Only evaluated display fields cross into a Board. Instance keys remain in memory.
enum TerraformDisplay {
    private static let acronyms = Set("AWS API NLB GWLB IGW TG NAT VPC DB DNS ALB EC2 VPN S3 RDS IAM ECS EKS CDN IP HTTP HTTPS ACL EIP EFS EBS SQS SNS KMS LB SQL AZ".split(separator: " ").map(String.init))

    static func humanize(_ text: String) -> String {
        text.split(whereSeparator: { $0 == "_" || $0 == "-" }).map {
            acronyms.contains($0.uppercased()) ? $0.uppercased() : $0.capitalized
        }.joined(separator: " ")
    }

    static func safe(_ value: TerraformValue?, pattern: String = #"^[a-zA-Z0-9][a-zA-Z0-9_. -]{0,47}$"#) -> String? {
        guard case let .string(s) = value, s.utf8.count <= 96,
              s.range(of: pattern, options: .regularExpression) == s.startIndex..<s.endIndex,
              s.range(of: #"(?i)password|secret|token|private.key|credential|^(AKIA|ASIA|ghp_|sk-)|[a-z0-9]{28}"#, options: .regularExpression) == nil
        else { return nil }
        return s
    }

    static func addressKey(_ address: String) -> String {
        guard address.contains("[\"") else { return address }
        let digest = SHA256.hash(data: Data(address.utf8))
        return "sha256:" + digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func displayValue(_ field: String, in block: TerraformBlock) -> TerraformValue? {
        guard let attribute = block.attributes[field] else { return nil }
        // AZs are a typed exception: common projects key subnets by AZ. The
        // caller must apply the strict zone pattern before using that value.
        guard !attribute.usesInstanceKey || field == "availability_zone" else { return nil }
        func sensitiveReference(_ reference: String) -> Bool {
            reference.range(of: #"(?i)password|secret|token|private.key|credential|access.key|user.data"#,
                            options: .regularExpression) != nil
        }
        guard !attribute.references.contains(where: sensitiveReference) else { return nil }
        if attribute.references.contains(where: { $0 == "each" || $0.hasPrefix("each.") }),
           block.attributes["for_each"]?.references.contains(where: sensitiveReference) == true { return nil }
        return attribute.value
    }

    static func cidr(in block: TerraformBlock) -> String? {
        safe(displayValue("cidr_block", in: block), pattern: #"^[0-9a-fA-F:.]{2,39}/[0-9]{1,3}$"#)
    }

    static func region(in block: TerraformBlock) -> String? {
        safe(displayValue("region", in: block), pattern: #"^[a-z]{2}(-[a-z]+)+-[0-9]+$"#)
    }

    private static let templates = Dictionary(grouping: ComponentTemplate.library, by: \.title)

    // Only expose a small vocabulary of non-sensitive deployment roles. Arbitrary
    // for_each keys (including AZs used as instance keys) remain private.
    private static func instanceSuffix(_ address: String) -> String? {
        guard let start = address.firstIndex(of: "["), address.last == "]" else { return nil }
        let key = String(address[address.index(after: start)...].dropLast())
        if let index = Int(key), index >= 0, index < Int.max {
            return String(format: "%02ld", index + 1)
        }
        for role in ["blue", "green", "canary", "primary", "secondary", "east", "west"] where key == "\"\(role)\"" {
            return role.capitalized
        }
        return nil
    }

    static func finishNames(_ nodes: inout [String: DiagramNode], configured: Set<String>) {
        let groups = Dictionary(grouping: nodes.keys) { nodes[$0]!.title.lowercased() }
        var reserved = Set(groups.keys)
        for key in groups.keys.sorted() {
            let ids = groups[key]!.sorted()
            let preserve = Set(ids.filter { configured.contains($0) }).only
            var number = 1
            for id in ids {
                var node = nodes[id]!
                if ids.count > 1 && id != preserve {
                    let base = node.title
                    if let suffix = instanceSuffix(id),
                       reserved.insert((base + " " + suffix).lowercased()).inserted {
                        node.title += " " + suffix
                    } else {
                        repeat {
                            node.title = base + String(format: " %02ld", number)
                            number += 1
                        } while !reserved.insert(node.title.lowercased()).inserted
                    }
                }
                fit(&node)
                nodes[id] = node
            }
        }
    }

    private static func generatedTitle(_ resource: TerraformResource, base: String, az: String?) -> String {
        let words = base.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var suffix: String?
        switch resource.type {
        case "aws_vpc": suffix = "VPC"
        case "aws_subnet":
            if let az, let last = az.split(separator: "-").last, !words.contains(last),
               words.last != last.suffix(1) { suffix = last.uppercased() }
        case "aws_lb", "aws_alb":
            guard !words.contains(where: { ["alb","nlb","lb","gwlb","balancer"].contains($0) }) else { return base }
            switch resource.block.attributes["load_balancer_type"]?.value {
            case .string("network"): suffix = "NLB"
            case .string("application"): suffix = "ALB"
            case .string("gateway"): suffix = "GWLB"
            default: suffix = resource.type == "aws_alb" ? "ALB" : "LB"
            }
        case "aws_lb_target_group":
            if !words.contains("tg") { suffix = "Target Group" }
        case "aws_internet_gateway":
            if !words.contains("igw") { suffix = "Gateway" }
        case "aws_route_table", "aws_default_route_table":
            if !words.contains("rt") { suffix = "Routes" }
        default: break
        }
        guard let suffix, !base.lowercased().hasSuffix(suffix.lowercased()),
              !words.contains(Substring(suffix.lowercased())) else { return base }
        return base + " " + suffix
    }

    static func node(_ r: TerraformResource, mapping: TerraformMapping?, zone: Bool,
                     classification: String?, region: String?, configured: inout Set<String>, options: TerraformDiagramOptions) -> DiagramNode {
        let display = r.displayMetadata
        let logical = display["name"] ?? ""
        let type = display["type"] ?? ""
        func field(_ key: String) -> String? { safe(displayValue(key, in: r.block)) }
        var tag: String?
        if case let .object(tags) = displayValue("tags", in: r.block) { tag = safe(tags["Name"]) }
        let explicit = ["name", "identifier", "function_name", "bucket", "cluster_identifier", "replication_group_id"].compactMap(field).first
        let fallback = humanize(logical)
        if tag != nil || explicit != nil { configured.insert(r.address) }
        let cidr = cidr(in: r.block)
        let az = safe(displayValue("availability_zone", in: r.block), pattern: #"^[a-z]{2}(-[a-z]+)+-[0-9]+[a-z]$"#)
        let title = tag ?? explicit ?? generatedTitle(r, base: fallback.isEmpty ? humanize(type) : fallback, az: az)
        let size = field("instance_type") ?? field("instance_class") ?? field("node_type")
        let engine = field("engine")
        var detail = mapping?.description ?? humanize(type)
        if type == "aws_lb", let kind = field("load_balancer_type"), ["application","network","gateway"].contains(kind) {
            detail = kind.capitalized + " Load Balancer"
        }
        if let engine {
            detail = ["postgres": "PostgreSQL", "mysql": "MySQL", "aurora-postgresql": "Aurora PostgreSQL",
                      "redis": "Redis", "mariadb": "MariaDB"][engine] ?? humanize(engine)
        }
        if let classification { detail = classification + " Subnet" }
        let subtitle = options.includeSubtitles ? [detail, size, cidr, az].compactMap { $0 }.joined(separator: " · ") : ""
        let templateName = !zone && mapping?.template == "Zone / Container" ? "Network" : mapping?.template ?? "Component"
        let t = templates[templateName]?.first ?? .defaultTemplate
        let tint: NodeTint
        switch type {
        case "aws_vpc": tint = .blue
        case "aws_subnet": tint = classification == "Public" ? .green : .gray
        case "aws_security_group", "aws_network_acl", "aws_iam_role", "aws_iam_policy",
             "aws_secretsmanager_secret", "aws_kms_key": tint = .red
        case "aws_instance", "aws_ecs_service", "aws_eks_node_group", "aws_lambda_function": tint = .purple
        case "aws_db_instance", "aws_rds_cluster": tint = .orange
        case "aws_lb", "aws_alb", "aws_lb_target_group", "aws_route_table", "aws_internet_gateway": tint = .blue
        default: tint = t.tint
        }
        var metadata = [NodeMetadataField]()
        func add(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { metadata.append(.init(key: key, value: value)) }
        }
        add("Terraform address", addressKey(r.address))
        add("Terraform type", type)
        add("Terraform name", logical)
        add("Provider", r.provider + (r.providerAlias.map { "." + $0 } ?? ""))
        add("Module", r.modulePath)
        add("Region", Self.region(in: r.block) ?? region)
        add("Availability Zone", az)
        add("CIDR", cidr)
        add("Instance type", size)
        add("Engine", engine)
        add("Source file", safe(.string((r.block.location.file as NSString).lastPathComponent)))
        add("Source line", String(r.block.location.line))
        let shape: NodeShape = !zone && t.shape == .container ? .roundedCard : t.shape
        if let classification { add("Network access", classification) }
        if type == "aws_db_instance", case let .bool(enabled) = displayValue("multi_az", in: r.block) {
            add("Multi-AZ", enabled ? "Enabled" : "Disabled")
        }
        return DiagramNode(title: title, subtitle: subtitle, symbolName: t.symbolName, x: 0, y: 0,
                               width: 192, height: 96, tint: tint, category: t.category, shape: shape,
                               fillStyle: !zone && t.shape == .container ? .accentBar : t.fillStyle,
                               borderStyle: !zone && t.shape == .container ? .solid : t.borderStyle, metadata: metadata)
    }

    private static func fit(_ node: inout DiagramNode) {
        let shape = node.shape
        let title = node.title
        let subtitle = node.subtitle
        let rect = CGRect(origin: .zero, size: node.size)
        let titleWidth = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)]).width
        let subWidth = (subtitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
        let extra = max(titleWidth - BoardRenderer.nodeTitleRect(in: rect, shape: shape).width,
                        subWidth - BoardRenderer.nodeSubtitleRect(in: rect, shape: shape).width)
        node.width += max(0, ceil((extra + 8) / 32) * 32)
    }
}
