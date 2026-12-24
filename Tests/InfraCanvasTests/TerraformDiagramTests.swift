import AppKit
import TerraformImport
import XCTest
@testable import InfraCanvas

final class TerraformDiagramTests: XCTestCase {
    private func fixture(_ path: String = "ThreeTier") throws -> TerraformImportResult {
        try TerraformImporter.load(XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/" + path))
    }

    private func parse(_ text: String) throws -> TerraformImportResult {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tf")
        defer { try? FileManager.default.removeItem(at: file) }
        try text.write(to: file, atomically: true, encoding: .utf8)
        return try TerraformImporter.load(file)
    }

    private func node(_ address: String, _ result: TerraformDiagramResult) throws -> DiagramNode {
        try XCTUnwrap(result.board.nodes.first { $0.id == result.nodeIDs[address] })
    }

    private func checkLayout(_ result: TerraformDiagramResult) throws {
        var siblings = [String: [CGRect]]()
        for (id, key) in result.nodeIDs {
            let item = try XCTUnwrap(result.board.nodes.first { $0.id == key })
            let rect = CGRect(origin: item.position, size: item.size)
            if let parent = result.parents[id] {
                let zone = try node(parent, result)
                XCTAssertEqual(zone.shape, .container)
                var bounds = CGRect(origin: zone.position, size: zone.size)
                bounds.size.height -= 64
                XCTAssertTrue(bounds.contains(rect), id)
            }
            let group = result.parents[id] ?? ""
            XCTAssertFalse(siblings[group, default: []].contains { $0.intersects(rect) }, id)
            siblings[group, default: []].append(rect)
        }
    }

    func testThreeTier() throws {
        let input = try fixture()
        let result = try TerraformDiagramBuilder.build(input)
        let again = try TerraformDiagramBuilder.build(input)
        XCTAssertEqual(result.board.nodes.map(\.position), again.board.nodes.map(\.position))
        XCTAssertEqual(result.board.nodes.count, 14)
        XCTAssertEqual(result.filtered.count, 3)
        XCTAssertEqual(result.collapsed.count, 6)
        XCTAssertTrue(result.unmapped.isEmpty)
        try checkLayout(result)
        let network = "aws_vpc.main"
        for az in ["us-east-1a", "us-east-1b"] {
            let suffix = "[\"\(az)\"]"
            XCTAssertEqual(result.parents["aws_instance.app" + suffix], "aws_subnet.app" + suffix)
            XCTAssertEqual(result.parents["aws_subnet.app" + suffix], network)
            XCTAssertTrue(try node("aws_subnet.public" + suffix, result).subtitle.contains("Public Subnet"))
            XCTAssertTrue(try node("aws_instance.app" + suffix, result).subtitle.contains("t3.micro"))
        }
        XCTAssertEqual(result.parents["aws_lb.front"], network)
        XCTAssertEqual(result.parents["aws_db_instance.postgres"], network)
        XCTAssertEqual(try node("aws_db_instance.postgres", result).shape, .cylinder)
        XCTAssertEqual(try node("aws_lb.front", result).subtitle, "Application Load Balancer")
        XCTAssertTrue(try node(network, result).metadata.contains { $0.key == "Region" && $0.value == "us-east-1" })
        XCTAssertEqual(result.board.edges.filter { $0.hasArrow }.count, 3)
        XCTAssertFalse(result.board.edges.contains { $0.targetNodeID == result.nodeIDs["aws_db_instance.postgres"] })
        let dependency = try TerraformDiagramBuilder.build(input, options: .init(mode: .dependency, includeSecurityGroups: true))
        XCTAssertEqual(dependency.board.nodes.count, 23)
        try checkLayout(dependency)
        XCTAssertTrue(dependency.board.edges.allSatisfy { $0.kind == .dependency && $0.endArrow == .open })
        XCTAssertTrue(dependency.board.edges.contains {
            $0.sourceNodeID == dependency.nodeIDs["aws_lb.front"] &&
            $0.targetNodeID == dependency.nodeIDs["aws_internet_gateway.edge"]
        })
    }

    func testTierRowsNamesAndAssociations() throws {
        let input = try fixture()
        let result = try TerraformDiagramBuilder.build(input)
        let second = try TerraformDiagramBuilder.build(input)
        XCTAssertEqual(result.board.nodes.map(\.title), second.board.nodes.map(\.title))
        XCTAssertEqual(Set(result.board.nodes.map(\.title)).count, result.board.nodes.count)
        XCTAssertEqual(Set(result.nodeIDs.keys).union(result.filtered).union(result.collapsed),
                       Set(input.graph.resources.map(\.address)))
        XCTAssertEqual(try node("aws_vpc.main", result).title, "Main VPC")
        let lb = try node("aws_lb.front", result)
        let db = try node("aws_db_instance.postgres", result)
        let group = try node("aws_lb_target_group.app", result)
        let routes = try node("aws_route_table.public", result)
        XCTAssertEqual(lb.title, "Front ALB")
        XCTAssertEqual(group.title, "App Target Group")
        XCTAssertTrue(db.metadata.contains { $0.key == "Multi-AZ" && $0.value == "Enabled" })
        XCTAssertTrue(db.metadata.contains { $0.key == "DB subnet group" })
        XCTAssertEqual(lb.y, group.y)
        XCTAssertEqual(group.y, db.y)
        XCTAssertTrue(result.board.edges.contains { $0.sourceNodeID == lb.id && $0.targetNodeID == group.id && $0.hasArrow })
        for (index, az) in ["us-east-1a", "us-east-1b"].enumerated() {
            let key = "[\"\(az)\"]"
            let front = try node("aws_subnet.public" + key, result)
            let app = try node("aws_subnet.app" + key, result)
            let data = try node("aws_subnet.db" + key, result)
            let server = try node("aws_instance.app" + key, result)
            let suffix = az.suffix(2).uppercased()
            XCTAssertEqual([front.title, app.title, data.title], ["Public " + suffix, "App " + suffix, "DB " + suffix])
            XCTAssertEqual(server.title, "App 0\(index + 1)")
            XCTAssertEqual([front.tint, app.tint, data.tint], [.green, .purple, .orange])
            XCTAssertEqual(front.y + front.height / 2, app.y + app.height / 2)
            XCTAssertEqual(data.y + data.height / 2, app.y + app.height / 2)
            XCTAssertEqual(front.x + front.width / 2, lb.x + lb.width / 2)
            XCTAssertEqual(data.x + data.width / 2, db.x + db.width / 2)
            XCTAssertTrue(index == 0 ? front.y > lb.y + lb.height : front.y + front.height < lb.y)
            for (source, target) in [(routes, front), (lb, front), (db, data)] {
                let links = result.board.edges.filter { $0.sourceNodeID == source.id && $0.targetNodeID == target.id }
                XCTAssertEqual(links.count, 1)
                XCTAssertEqual(links.first?.kind, .dependency)
                XCTAssertEqual(links.first?.endArrow, ConnectorArrowStyle.none)
                XCTAssertEqual(links.first?.startArrow, ConnectorArrowStyle.none)
            }
            XCTAssertTrue(result.board.edges.contains { $0.sourceNodeID == group.id && $0.targetNodeID == server.id && $0.hasArrow })
            XCTAssertEqual(server.metadata.first { $0.key == "Terraform address" }?.value,
                           TerraformDisplay.addressKey("aws_instance.app" + key))
        }
        XCTAssertEqual(result.board.edges.filter { $0.sourceNodeID == db.id || $0.targetNodeID == db.id }.count, 2)
        XCTAssertEqual(result.board.edges.count, 10)
        let security = try TerraformDiagramBuilder.build(input, options: .init(includeSecurityGroups: true))
        let permissions = security.board.edges.filter { $0.label == "Ingress permission" }
        XCTAssertEqual(permissions.count, 2)
        XCTAssertTrue(permissions.allSatisfy { $0.showsLabel && !$0.hasArrow && $0.kind == .dependency })
    }

    func testThreeAZsAndRepeatedNames() throws {
        let input = try parse("""
        resource "aws_vpc" "production_vpc" {}
        resource "aws_subnet" "front" {
          for_each = toset(["us-east-1c","us-east-1b","us-east-1a"])
          availability_zone = each.key
          vpc_id = aws_vpc.production_vpc.id
        }
        resource "aws_subnet" "data" {
          for_each = toset(["us-east-1b","us-east-1a","us-east-1c"])
          availability_zone = each.key
          vpc_id = aws_vpc.production_vpc.id
        }
        resource "aws_lb" "shared" {
          subnets = [aws_subnet.front["us-east-1b"].id, aws_subnet.front["us-east-1c"].id]
          name = "edge-custom"
        }
        resource "aws_db_subnet_group" "data" {
          subnet_ids = [aws_subnet.data["us-east-1a"].id, aws_subnet.data["us-east-1b"].id, aws_subnet.data["us-east-1c"].id]
        }
        resource "aws_db_instance" "primary" { db_subnet_group_name = aws_db_subnet_group.data.name }
        resource "aws_instance" "app" {
          count = 12
          subnet_id = aws_subnet.front["us-east-1a"].id
        }
        resource "aws_lambda_function" "release" { for_each = toset(["blue","green"]) }
        """)
        let result = try TerraformDiagramBuilder.build(input)
        try checkLayout(result)
        XCTAssertEqual(try node("aws_vpc.production_vpc", result).title, "Production VPC")
        XCTAssertEqual(try node("aws_instance.app[11]", result).title, "App 12")
        XCTAssertEqual(try node("aws_lambda_function.release[\"blue\"]", result).title, "Release Blue")
        let lb = try node("aws_lb.shared", result)
        XCTAssertEqual(lb.title, "edge-custom")
        let primary = try node("aws_db_instance.primary", result)
        XCTAssertFalse(primary.metadata.contains { $0.key == "Multi-AZ" })
        XCTAssertTrue(primary.subtitle.hasSuffix("3 subnets"))
        XCTAssertTrue(primary.metadata.contains { $0.key == "Subnets" })
        XCTAssertFalse(result.board.edges.contains { $0.sourceNodeID == primary.id })
        for az in ["us-east-1a","us-east-1b","us-east-1c"] {
            let front = try node("aws_subnet.front[\"\(az)\"]", result)
            let db = try node("aws_subnet.data[\"\(az)\"]", result)
            XCTAssertEqual(front.y + front.height / 2, db.y + db.height / 2)
            XCTAssertTrue(az.hasSuffix("c") ? front.y + front.height < lb.y : front.y > lb.y + lb.height)
        }
    }

    func testCatalogAndFallback() throws {
        let types = AWSResourceMapper.catalog.keys.sorted()
        let input = try parse(types.map { "resource \"\($0)\" \"app_server_01\" {}" }.joined(separator: "\n"))
        let result = try TerraformDiagramBuilder.build(input, options: .init(mode: .dependency, includeIAM: true, includeSecurityGroups: true))
        XCTAssertEqual(result.board.nodes.count, types.count)
        XCTAssertEqual(Set(result.board.nodes.map(\.title)).count, types.count)
        XCTAssertTrue(result.board.nodes.allSatisfy { $0.title.hasPrefix("App Server 01") })
        for mapping in AWSResourceMapper.catalog.values {
            XCTAssertTrue(ComponentTemplate.library.contains { $0.title == mapping.template }, mapping.template)
        }
        XCTAssertEqual(TerraformDisplay.humanize("production_db"), "Production DB")
        XCTAssertEqual(TerraformDisplay.humanize("public_alb"), "Public ALB")
        let unknown = try TerraformDiagramBuilder.build(fixture("Cases/sensitive.tf"))
        XCTAssertEqual(unknown.unmapped, ["custom_service.demo"])
        XCTAssertEqual(unknown.board.nodes.first?.title, "Demo")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(unknown.board), as: UTF8.self).contains("fixture-"))
    }

    @MainActor
    func testKeyAliasesStayOutOfPreviewsDocumentsAndExports() throws {
        let input = try parse("""
        resource "aws_instance" "worker" {
          for_each = toset(["private-index"])
          tags = { Name = "worker-${each.value}" }
          name = each.value
          instance_type = each.value
          engine = each.value
        }
        resource "aws_s3_bucket" "assets" {
          for_each = { "hidden-alias" = { display = "hidden-alias" } }
          bucket = each.value.display
        }
        resource "aws_instance" "api" {
          for_each = { "internal-route" = "internal-route" }
          tags = { Name = each["value"] }
        }
        resource "aws_instance" "other" {
          for_each = toset(["hidden-key"])
          name = each["key"]
        }
        """)
        let worker = try XCTUnwrap(input.graph.resource(at: "aws_instance.worker[\"private-index\"]"))
        XCTAssertEqual(worker.block.attributes["name"]?.value, .string("private-index"))
        XCTAssertEqual(worker.block.attributes["tags"]?.usesInstanceKey, true)
        let analysisURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tf")
        defer { try? FileManager.default.removeItem(at: analysisURL) }
        try """
        resource "aws_instance" "worker" {
          for_each = toset(["private-index"])
          tags = { Name = each.value }
          depends_on = [aws_instance.missing]
        }
        """.write(to: analysisURL, atomically: true, encoding: .utf8)
        let analysis = try TerraformAnalysis.load(analysisURL)
        let preview = try TerraformPreview(analysis: analysis, options: .init())
        XCTAssertFalse(preview.notices.isEmpty)
        XCTAssertEqual(preview.diagram.board.nodes.first?.title, "Worker")
        XCTAssertFalse(TerraformReceipt(preview).details.contains("private-index"))
        for mode in [TerraformDiagramOptions.Mode.architecture, .dependency] {
            let result = try TerraformDiagramBuilder.build(input, options: .init(mode: mode))
            XCTAssertEqual(Set(result.board.nodes.map(\.title)), ["Worker", "Assets", "API", "Other"])
            let document = try JSONEncoder().encode(BoardDocument(board: result.board))
            let svg = BoardExportRenderer(board: result.board).svgString()
            let mermaid = MermaidCodec.exportMermaid(board: result.board)
            for marker in ["private-index", "hidden-alias", "internal-route", "hidden-key"] {
                XCTAssertFalse(String(decoding: document, as: UTF8.self).contains(marker))
                XCTAssertFalse(svg.contains(marker))
                XCTAssertFalse(mermaid.contains(marker))
            }
        }
    }

    func testSafeMapDisplayValuesRemainAvailable() throws {
        let input = try parse("""
        resource "aws_instance" "worker" {
          for_each = { "private-index" = { display = "Blue Service", size = "t3.small" } }
          tags = { Name = each.value.display }
          instance_type = each.value.size
        }
        resource "aws_subnet" "network" {
          for_each = { "us-east-1a" = "10.0.0.0/24" }
          availability_zone = each.key
          cidr_block = each.value
        }
        """)
        let result = try TerraformDiagramBuilder.build(input)
        let worker = try node("aws_instance.worker[\"private-index\"]", result)
        XCTAssertEqual(worker.title, "Blue Service")
        XCTAssertTrue(worker.subtitle.contains("t3.small"))
        let subnet = try node("aws_subnet.network[\"us-east-1a\"]", result)
        XCTAssertTrue(subnet.subtitle.contains("us-east-1a"))
        XCTAssertTrue(subnet.subtitle.contains("10.0.0.0/24"))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(result.board), as: UTF8.self).contains("private-index"))
    }

    func testPrivacyAndFilters() throws {
        let input = try parse("""
        variable "hidden" {
          sensitive = true
          default = "never-export"
        }
        resource "aws_instance" "web_server" {
          for_each = toset(["private-index"])
          tags = { Name = var.hidden }
          name = var.hidden
          user_data = "private-content"
          password = "sensitive-content"
        }
        resource "aws_s3_bucket" "assets" {
          bucket = "explicit"
          tags = { Name = "Static Assets" }
        }
        data "aws_instance" "lookup" {}
        resource "aws_iam_role" "role" {}
        """)
        let result = try TerraformDiagramBuilder.build(input)
        XCTAssertEqual(result.filtered.count, 2)
        XCTAssertEqual(Set(result.board.nodes.map(\.title)), ["Static Assets","Web Server"])
        let json = String(decoding: try JSONEncoder().encode(result.board), as: UTF8.self)
        for marker in ["never-export","private-index","private-content","sensitive-content","var.hidden"] {
            XCTAssertFalse(json.contains(marker))
        }
        XCTAssertTrue(json.contains("sha256:"))
        let all = try TerraformDiagramBuilder.build(input, options: .init(includeIAM: true, includeDataSources: true, includeSubtitles: false))
        XCTAssertEqual(all.board.nodes.count, 4)
        XCTAssertTrue(all.board.nodes.allSatisfy { $0.subtitle.isEmpty })
    }

    func testRoutesMultipleNetworksAndCycles() throws {
        let neutral = try TerraformDiagramBuilder.build(fixture("Network"))
        XCTAssertFalse(try node("aws_subnet.public", neutral).subtitle.contains("Public"))
        XCTAssertEqual(try node("aws_subnet.private", neutral).tint, .gray)
        let input = try parse("""
        resource "aws_vpc" "a" {}
        resource "aws_vpc" "b" {}
        resource "aws_subnet" "a" { vpc_id = aws_vpc.a.id }
        resource "aws_subnet" "b" { vpc_id = aws_vpc.b.id }
        resource "aws_internet_gateway" "igw" { vpc_id = aws_vpc.a.id }
        resource "aws_route_table" "rt" { vpc_id = aws_vpc.a.id }
        resource "aws_main_route_table_association" "main" {
          vpc_id = aws_vpc.a.id
          route_table_id = aws_route_table.rt.id
        }
        resource "aws_route" "internet" {
          route_table_id = aws_route_table.rt.id
          destination_cidr_block = "0.0.0.0/0"
          gateway_id = aws_internet_gateway.igw.id
        }
        resource "aws_instance" "a" {
          subnet_id = aws_subnet.a.id
          depends_on = [aws_instance.b]
          other = aws_instance.b.id
        }
        resource "aws_instance" "b" {
          subnet_id = aws_subnet.b.id
          depends_on = [aws_instance.a]
        }
        """)
        let result = try TerraformDiagramBuilder.build(input, options: .init(mode: .dependency))
        try checkLayout(result)
        XCTAssertTrue(try node("aws_subnet.a", result).subtitle.contains("Public"))
        XCTAssertFalse(try node("aws_subnet.b", result).subtitle.contains("Public"))
        XCTAssertEqual(result.parents["aws_subnet.b"], "aws_vpc.b")
        XCTAssertEqual(result.board.edges.filter {
            $0.sourceNodeID == result.nodeIDs["aws_instance.a"] && $0.targetNodeID == result.nodeIDs["aws_instance.b"]
        }.count, 1)
        let flat = try TerraformDiagramBuilder.build(input, options: .init(groupByVPC: false, groupBySubnet: false, automaticallyArrange: false))
        XCTAssertTrue(flat.parents.isEmpty)
        try checkLayout(flat)
    }

    func testConditionalListenerKeepsPossibleDependenciesWithoutForwarding() throws {
        let source = """
        variable "blue" {}
        resource "aws_lb" "front" {}
        resource "aws_lb_target_group" "blue" {}
        resource "aws_lb_target_group" "green" {}
        locals {
          chosen = var.blue ? aws_lb_target_group.blue.arn : aws_lb_target_group.green.arn
        }
        resource "aws_lb_listener" "web" {
          load_balancer_arn = aws_lb.front.arn
          default_action {
            type = "forward"
            target_group_arn = local.chosen
          }
        }
        """
        let input = try parse(source)
        let candidates = input.graph.dependencies(of: "aws_lb_listener.web").filter(\.hasUnresolvedConditional)
        XCTAssertEqual(Set(candidates.map(\.target)), ["aws_lb_target_group.blue", "aws_lb_target_group.green"])
        XCTAssertTrue(input.diagnostics.contains { $0.code == .unresolvedConditional })
        let architecture = try TerraformDiagramBuilder.build(input)
        XCTAssertTrue(architecture.board.edges.isEmpty)
        let dependency = try TerraformDiagramBuilder.build(input, options: .init(mode: .dependency))
        XCTAssertEqual(dependency.board.edges.count, 3)
        XCTAssertTrue(dependency.board.edges.allSatisfy { $0.kind == .dependency && $0.endArrow == .open })
        for (flag, group) in [("true", "blue"), ("false", "green")] {
            let known = try parse(source.replacingOccurrences(of: "var.blue ?", with: flag + " ?"))
            let result = try TerraformDiagramBuilder.build(known)
            XCTAssertEqual(result.board.edges.count, 1)
            XCTAssertEqual(result.board.edges.first?.targetNodeID, result.nodeIDs["aws_lb_target_group." + group])
            XCTAssertEqual(result.board.edges.first?.endArrow, .filled)
            XCTAssertFalse(known.diagnostics.contains { $0.code == .unresolvedConditional })
        }
    }

    func testConditionalRoutesAndAssociationsAvoidFalsePublicClassification() throws {
        let input = try parse("""
        variable "enabled" {}
        resource "aws_vpc" "main" {}
        resource "aws_subnet" "a" { vpc_id = aws_vpc.main.id }
        resource "aws_subnet" "b" { vpc_id = aws_vpc.main.id }
        resource "aws_subnet" "c" { vpc_id = aws_vpc.main.id }
        resource "aws_internet_gateway" "igw" {}
        resource "aws_route_table" "main" {
          route {
            cidr_block = "0.0.0.0/0"
            gateway_id = true ? aws_internet_gateway.igw.id : null
          }
        }
        resource "aws_main_route_table_association" "main" {
          vpc_id = aws_vpc.main.id
          route_table_id = aws_route_table.main.id
        }
        resource "aws_route_table" "other" {
          route {
            cidr_block = "0.0.0.0/0"
            gateway_id = var.enabled ? aws_internet_gateway.igw.id : null
          }
        }
        resource "aws_route_table_association" "a" {
          subnet_id = aws_subnet.a.id
          route_table_id = aws_route_table.other.id
        }
        resource "aws_route_table_association" "b" {
          subnet_id = var.enabled ? aws_subnet.b.id : null
          route_table_id = aws_route_table.other.id
        }
        resource "aws_route" "external" {
          route_table_id = aws_route_table.other.id
          destination_cidr_block = "0.0.0.0/0"
          gateway_id = var.enabled ? aws_internet_gateway.igw.id : null
        }
        """)
        let relationships = try TerraformRelationships(input.graph)
        XCTAssertNil(relationships.subnetInfo("aws_subnet.a").classification)
        XCTAssertNil(relationships.subnetInfo("aws_subnet.b").table)
        XCTAssertEqual(relationships.subnetInfo("aws_subnet.c").classification, "Public")
        let diagram = try TerraformDiagramBuilder.build(input)
        let gatewayLinks = diagram.board.edges.filter { $0.targetNodeID == diagram.nodeIDs["aws_internet_gateway.igw"] }
        XCTAssertEqual(gatewayLinks.count, 1)
        XCTAssertEqual(gatewayLinks.first?.sourceNodeID, diagram.nodeIDs["aws_route_table.main"])
    }

    func testUnknownPlacementAndConditionalAttachmentRemainUnconfirmed() throws {
        let input = try parse("""
        variable "enabled" { sensitive = true }
        resource "aws_subnet" "a" {}
        resource "aws_subnet" "b" {}
        resource "aws_instance" "web" {
          subnet_id = var.enabled ? aws_subnet.a.id : null
        }
        resource "aws_lb" "app" {
          subnets = [aws_subnet.a.id, var.enabled ? aws_subnet.b.id : null]
        }
        resource "aws_lb_target_group" "app" {}
        resource "aws_lb_target_group_attachment" "web" {
          count = var.enabled ? 1 : 0
          target_group_arn = aws_lb_target_group.app.arn
          target_id = aws_instance.web.id
        }
        """)
        let diagram = try TerraformDiagramBuilder.build(input)
        XCTAssertNil(diagram.parents["aws_instance.web"])
        XCTAssertNil(diagram.parents["aws_lb.app"])
        XCTAssertTrue(diagram.board.edges.isEmpty)
        XCTAssertFalse(try node("aws_lb.app", diagram).metadata.contains { $0.key == "Subnets" })
        XCTAssertTrue(input.graph.dependencies(of: "aws_instance.web").first?.hasUnresolvedConditional == true)
    }

    func testPartialPlacementAndSecurity() throws {
        let input = try parse("""
        resource "aws_vpc" "v" {}
        resource "aws_subnet" "s" {
          vpc_id = aws_vpc.v.id
          map_public_ip_on_launch = true
        }
        resource "aws_lb" "multi" { subnets = [aws_subnet.s.id, "subnet-external"] }
        resource "aws_security_group" "app" { vpc_id = aws_vpc.v.id }
        resource "aws_instance" "web" {
          subnet_id = aws_subnet.s.id
          vpc_security_group_ids = [aws_security_group.app.id]
        }
        resource "aws_s3_bucket" "assets" { bucket = "site-assets" }
        resource "aws_vpc_endpoint" "s3" {
          vpc_id = aws_vpc.v.id
          service_name = aws_s3_bucket.assets.id
        }
        """)
        let result = try TerraformDiagramBuilder.build(input, options: .init(includeSecurityGroups: true))
        XCTAssertNil(result.parents["aws_lb.multi"])
        XCTAssertNil(result.parents["aws_s3_bucket.assets"])
        XCTAssertEqual(try node("aws_s3_bucket.assets", result).title, "site-assets")
        XCTAssertEqual(try node("aws_subnet.s", result).tint, .purple)
        XCTAssertFalse(try node("aws_subnet.s", result).metadata.contains { $0.key == "Network access" })
        XCTAssertEqual(result.board.edges.count, 1)
        XCTAssertEqual(result.board.edges.first?.endArrow, ConnectorArrowStyle.none)
        let vpcOnly = try TerraformDiagramBuilder.build(input, options: .init(groupBySubnet: false))
        XCTAssertEqual(vpcOnly.parents["aws_instance.web"], "aws_vpc.v")
        try checkLayout(vpcOnly)
    }

    func testHundredsOfResources() throws {
        let input = try parse("""
        resource "aws_instance" "worker" { count = 400 }
        """)
        let result = try TerraformDiagramBuilder.build(input)
        XCTAssertEqual(result.board.nodes.count, 400)
        try checkLayout(result)
    }

    @MainActor
    func testDocumentAndPreview() throws {
        let result = try TerraformDiagramBuilder.build(fixture())
        let store = BoardStore(board: result.board)
        let directory = ProcessInfo.processInfo.environment["TERRAFORM_SAMPLE_DIR"].map { URL(fileURLWithPath: $0) }
        let file = (directory ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(directory == nil ? UUID().uuidString : "ThreeTier").appendingPathExtension("infracanvas")
        defer { if directory == nil { try? FileManager.default.removeItem(at: file) } }
        try store.save(to: file)
        let reopened = BoardStore()
        try reopened.load(from: file)
        XCTAssertEqual(reopened.board.nodes, result.board.nodes)
        XCTAssertEqual(reopened.board.edges, result.board.edges)
        if let directory {
            for appearance in [BoardExportAppearance.light, .dark] {
                let renderer = BoardExportRenderer(board: reopened.board, options: .init(appearance: appearance,
                    backgroundMode: .solid, scale: 1, padding: 32))
                let name = appearance == .light ? "ThreeTier.png" : "ThreeTier-Dark.png"
                try renderer.writePNG(to: directory.appendingPathComponent(name))
            }
        }
        for newPage in [false, true] {
            let before = store.board
            store.insertTerraformDiagram(result, intoNewPage: newPage)
            XCTAssertTrue(store.canUndo)
            store.undo()
            XCTAssertEqual(store.board, before)
        }
    }
}
