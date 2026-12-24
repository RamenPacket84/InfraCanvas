import Foundation
import TerraformImport
import XCTest

final class TerraformImportTests: XCTestCase {
    private func load(_ fixture: String) throws -> TerraformImportResult {
        try TerraformImporter.load(XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/" + fixture))
    }

    func testSingleFileAndMultiFileGraph() throws {
        let single = try load("Single/main.tf")
        XCTAssertEqual(single.graph.resources.count, 1)
        XCTAssertEqual(single.graph.resources.first?.block.attributes["instance_type"]?.value, .string("t3.micro"))
        let network = try load("Network")
        XCTAssertTrue(network.diagnostics.isEmpty)
        let graph = network.graph
        XCTAssertEqual(graph.resources.count, 7)
        XCTAssertEqual(graph.roots.map(\.address), ["aws_vpc.main"])
        let web = graph.dependencies(of: "aws_instance.web")
        XCTAssertTrue(web.contains { $0.target == "aws_subnet.public" && $0.attribute == "subnet_id" })
        XCTAssertTrue(web.contains { $0.kind == .explicit && $0.target == "aws_internet_gateway.main" && $0.location.line == 5 })
        XCTAssertEqual(graph.dependencies(of: "aws_subnet.public").map(\.target), ["aws_vpc.main"])
        XCTAssertTrue(graph.dependents(of: "aws_security_group.web").contains { $0.source == "aws_instance.web" })
        XCTAssertEqual(graph.dependencyOrder().count, 7)
        XCTAssertTrue(graph.dependencies(of: "aws_route_table.public").contains { $0.attribute == "route.gateway_id" })
    }

    func testModulesAndStaticExpressions() throws {
        let result = try load("Modules")
        XCTAssertTrue(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let graph = result.graph
        XCTAssertEqual(graph.resource(at: "aws_vpc.main")?.block.attributes["tags"]?.value, .object(["Name": .string("vpc-green")]))
        XCTAssertEqual(Array(graph.dependencyOrder().prefix(2)), ["aws_vpc.main", "module.network.aws_subnet.app"])
        XCTAssertEqual(graph.dependencyOrder().count, 4)
        XCTAssertTrue(graph.dependencies(of: "module.replica.aws_subnet.app").contains { $0.kind == .explicit && $0.target == "module.network.aws_subnet.app" })
        XCTAssertEqual(graph.dependencies(of: "aws_instance.web").first?.kind, .moduleOutput)
        XCTAssertEqual(graph.dependencies(of: "module.network.aws_subnet.app").first?.kind, .moduleInput)
    }

    func testExpansionAndSplat() throws {
        let graph = try load("Cases/repetition.tf").graph
        XCTAssertEqual(graph.resources.count, 6)
        let link = "custom_link.pair[\"green\"]"
        XCTAssertEqual(graph.resource(at: link)?.block.attributes["label"]?.value, .string("green"))
        XCTAssertEqual(graph.resource(at: "custom_node.worker[1]")?.block.attributes["index"]?.value, .number(1))
        let edges = graph.dependencies(of: link)
        XCTAssertEqual(edges.filter { $0.attribute == "primary" }.map(\.target), ["custom_node.worker[0]"])
        XCTAssertEqual(edges.filter { $0.attribute == "nodes" }.count, 2)
        XCTAssertTrue(edges.contains { $0.kind == .dataSource })
        XCTAssertTrue(graph.resource(at: "custom_node.pending")?.expansionUnresolved == true)
    }

    func testCyclesMissingAndSyntaxRecovery() throws {
        let graph = try load("Cases/errors.tf").graph
        XCTAssertEqual(graph.cycles(), [["custom_peer.a", "custom_peer.b"]])
        XCTAssertEqual(graph.unresolved.map(\.target), ["custom_peer.absent"])
        XCTAssertTrue(graph.dependencyOrder().isEmpty)
        let broken = try load("Cases/broken.tf")
        XCTAssertTrue(broken.diagnostics.contains { $0.code == .syntax })
        XCTAssertEqual(broken.graph.resources.map(\.name), ["after", "before"])
    }

    func testSensitiveValuesAndSymbolicFunctions() throws {
        let result = try load("Cases/sensitive.tf")
        let resource = try XCTUnwrap(result.graph.resources.first)
        XCTAssertEqual(resource.providerAlias, "west")
        XCTAssertEqual(resource.block.attributes["credential"]?.value, .sensitive)
        XCTAssertEqual(resource.block.attributes["description"]?.value, .string("A multiline\ndescription.\n"))
        XCTAssertEqual(resource.block.attributes["unknown"]?.value, .unknown)
        XCTAssertTrue(result.diagnostics.contains { $0.code == .unsupportedExpression })
        XCTAssertFalse(String(describing: result).contains("fixture-secret-marker"))
        XCTAssertFalse(String(describing: result.diagnostics).contains("fixture-sensitive-path"))
        XCTAssertEqual(Set(resource.displayMetadata.keys), ["name", "mode", "type"])
    }

    func testThreeTierDeterminism() throws {
        let a = try load("ThreeTier"), b = try load("ThreeTier")
        XCTAssertEqual(a.graph.resources.count, 23)
        XCTAssertTrue(a.diagnostics.isEmpty)
        XCTAssertEqual(a.graph.dependencyOrder().count, 23)
        XCTAssertEqual(a.graph.resources, b.graph.resources)
        XCTAssertEqual(a.graph.edges, b.graph.edges)
        XCTAssertEqual(a.modules, b.modules)
        XCTAssertEqual(a.diagnostics, b.diagnostics)
        XCTAssertTrue(a.graph.dependencies(of: "aws_db_instance.postgres").contains { $0.target == "aws_db_subnet_group.db" })
        XCTAssertTrue(a.graph.dependencies(of: "aws_lb_listener.http").contains { $0.target == "aws_lb_target_group.app" })
    }

    func testConditionalProvenanceSurvivesModuleInputsOutputsAndMemoization() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let child = root.appendingPathComponent("network")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try """
        variable "enabled" {}
        resource "aws_subnet" "a" {}
        module "network" {
          source = "./network"
          subnet = var.enabled ? aws_subnet.a.id : null
        }
        resource "aws_instance" "outer" { subnet_id = module.network.chosen }
        resource "aws_instance" "direct" { subnet_id = aws_subnet.a.id }
        """.write(to: root.appendingPathComponent("main.tf"), atomically: true, encoding: .utf8)
        try """
        variable "subnet" {}
        locals { selected = var.subnet }
        resource "aws_instance" "inner" { subnet_id = local.selected }
        output "chosen" { value = local.selected }
        """.write(to: child.appendingPathComponent("module.tf"), atomically: true, encoding: .utf8)
        let result = try TerraformImporter.load(root)
        for id in ["module.network.aws_instance.inner", "aws_instance.outer", "aws_instance.direct"] {
            let edge = try XCTUnwrap(result.graph.dependencies(of: id).first)
            XCTAssertEqual(edge.target, "aws_subnet.a")
            XCTAssertEqual(edge.hasUnresolvedConditional, id != "aws_instance.direct")
        }
        XCTAssertEqual(result.diagnostics.filter { $0.code == .unresolvedConditional }.count, 2)
    }

    func testLargeGraphAndSymbolicOperands() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tf")
        defer { try? FileManager.default.removeItem(at: url) }
        var declarations = ["resource \"custom_node\" \"n0\" {}"]
        for i in 1..<1000 {
            declarations.append("resource \"custom_node\" \"n\(i)\" { parent = custom_node.n\(i - 1).id }")
        }
        declarations.append("resource \"custom_node\" \"symbolic\" { test = custom_node.n1.id == custom_node.n2.id }")
        try declarations.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let result = try TerraformImporter.load(url)
        XCTAssertEqual(result.graph.dependencyOrder().count, 1001)
        XCTAssertTrue(result.graph.cycles().isEmpty)
        XCTAssertEqual(result.graph.dependencies(of: "custom_node.symbolic").map(\.target), ["custom_node.n1", "custom_node.n2"])
        XCTAssertTrue(result.diagnostics.contains { $0.code == .unsupportedExpression })
    }

    func testCancelledImport() async throws {
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try TerraformImporter.load(URL(fileURLWithPath: "/"))
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testBoundaryAndExpansionLimits() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("selected")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        try """
        module "escape" { source = "../" }
        module "remote" { source = "registry/example" }
        module "cycle" { source = "./" }
        module "missing" { source = "./missing" }
        resource "custom_node" "big" { count = 100000000 }
        resource "custom_node" "big" {}
        """.write(to: root.appendingPathComponent("main.tf"), atomically: true, encoding: .utf8)
        let privateFile = temp.appendingPathComponent("private.tfvars")
        try "resource \"never\" \"loaded\" {}".write(to: privateFile, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.tf"), withDestinationURL: privateFile)
        let result = try TerraformImporter.load(root)
        XCTAssertEqual(result.graph.resources.map(\.address), ["custom_node.big"])
        let codes = Set(result.diagnostics.map(\.code))
        XCTAssertTrue(codes.isSuperset(of: [.duplicate, .expansionLimit, .unreadableFile, .externalModule, .recursiveModule, .unavailableModule]))
    }
}
