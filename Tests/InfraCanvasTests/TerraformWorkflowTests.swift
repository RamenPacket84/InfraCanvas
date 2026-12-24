import AppKit
import Combine
import SwiftUI
import TerraformImport
import XCTest
@testable import InfraCanvas

@MainActor
final class TerraformWorkflowTests: XCTestCase {
    private func fixture(_ name: String = "ThreeTier") throws -> URL {
        try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/" + name)
    }

    private func sample() throws -> TerraformPreview {
        try TerraformPreview(analysis: TerraformAnalysis.load(fixture()), options: .init())
    }

    func testDefaultsSummaryAndLiveOptions() throws {
        let analysis = try TerraformAnalysis.load(fixture())
        let options = TerraformDiagramOptions()
        XCTAssertEqual(options.mode, .architecture)
        XCTAssertTrue(options.automaticallyArrange && options.groupByVPC && options.groupBySubnet)
        XCTAssertTrue(options.showAssociations && options.includeSubtitles)
        XCTAssertFalse(options.includeIAM || options.includeSecurityGroups || options.includeDataSources)
        XCTAssertNil(options.includeSupportingResources)
        let preview = try TerraformPreview(analysis: analysis, options: options)
        XCTAssertEqual(analysis.name, "ThreeTier")
        XCTAssertEqual(analysis.input.fileCount, 2)
        XCTAssertEqual(analysis.providers, "AWS")
        XCTAssertEqual(analysis.input.graph.resources.count, 23)
        XCTAssertEqual(analysis.references, analysis.input.graph.edges.count)
        XCTAssertEqual(analysis.vpcs, 1)
        XCTAssertEqual(analysis.subnets, 6)
        XCTAssertEqual(preview.zones, 7)
        XCTAssertEqual(preview.components, 7)
        XCTAssertEqual(preview.unsupportedTypes, 0)
        XCTAssertEqual(preview.diagram.board.edges.count, 10)
        XCTAssertEqual(preview.notices.count, 1)
        XCTAssertNotNil(preview.routes)
        let minimal = try TerraformPreview(analysis: analysis, options: .init(showAssociations: false))
        XCTAssertEqual(minimal.diagram.board.edges.count, 3)
        let dependency = try TerraformPreview(analysis: analysis, options: .init(mode: .dependency, showAssociations: false))
        XCTAssertTrue(dependency.diagram.collapsed.isEmpty)
        XCTAssertTrue(dependency.diagram.board.edges.allSatisfy { $0.kind == .dependency })
        XCTAssertGreaterThan(dependency.diagram.board.edges.count, preview.diagram.board.edges.count)
    }

    func testNewDocumentAndExports() throws {
        let source = BoardStore()
        let before = source.board
        let target = TerraformTarget(source)
        let preview = try sample()
        let store = try XCTUnwrap(target.apply(preview.diagram, name: "ThreeTier", destination: .document))
        XCTAssertFalse(store === source)
        XCTAssertEqual(source.board, before)
        XCTAssertFalse(source.isDirty)
        XCTAssertTrue(store.isDirty)
        XCTAssertNil(store.fileURL)
        XCTAssertEqual(store.board.name, "ThreeTier")
        XCTAssertEqual(store.board.nodes.count, 14)
        XCTAssertEqual(store.board.nodes.map(\.metadata), preview.diagram.board.nodes.map(\.metadata))
        let first = try XCTUnwrap(store.board.nodes.first)
        store.updateNode(first.id, title: "Edited VPC")
        XCTAssertEqual(store.board.nodes.first?.title, "Edited VPC")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".infracanvas")
        defer { try? FileManager.default.removeItem(at: url) }
        try store.save(to: url)
        let reopened = BoardStore()
        try reopened.load(from: url)
        XCTAssertEqual(reopened.board.nodes, store.board.nodes)
        XCTAssertEqual(reopened.board.edges, store.board.edges)
        let renderer = BoardExportRenderer(board: reopened.board, padding: 32, scale: 1)
        XCTAssertTrue(try renderer.pngData().starts(with: [137,80,78,71]))
        XCTAssertTrue(try renderer.pdfData().starts(with: Data("%PDF".utf8)))
        XCTAssertTrue(renderer.svgString().contains("<svg"))
    }

    func testRepeatedInsertionAndHistory() throws {
        let diagram = try sample().diagram
        let store = BoardStore(board: diagram.board)
        let target = TerraformTarget(store)
        let initial = store.board
        for _ in 0..<2 {
            let previous = store.board
            let camera = store.viewportOffset
            XCTAssertNotNil(target.apply(diagram, name: "Project", destination: .board))
            let after = store.board
            XCTAssertEqual(store.selectedNodeIDs.count, diagram.board.nodes.count)
            XCTAssertEqual(store.undoTitle, "Undo Import Terraform Configuration")
            let ids = Set(after.nodes.map(\.id))
            XCTAssertEqual(ids.count, after.nodes.count)
            XCTAssertEqual(Set(after.edges.map(\.id)).count, after.edges.count)
            XCTAssertTrue(after.edges.allSatisfy { ids.contains($0.sourceNodeID) && ids.contains($0.targetNodeID) })
            let right = previous.nodes.map { $0.x + $0.width }.max() ?? 0
            XCTAssertTrue(store.selectedNodes.allSatisfy { $0.x > right })
            store.undo()
            XCTAssertEqual(store.board, previous)
            XCTAssertEqual(store.viewportOffset, camera)
            XCTAssertEqual(store.redoTitle, "Redo Import Terraform Configuration")
            store.redo()
            XCTAssertEqual(store.board, after)
        }
        store.undo()
        store.undo()
        XCTAssertEqual(store.board, initial)
        XCTAssertFalse(store.isDirty)
    }

    func testPageIdentityAndUnavailableDestinations() throws {
        let diagram = try sample().diagram
        let store = BoardStore(board: diagram.board)
        let target = TerraformTarget(store)
        let before = store.pages
        XCTAssertNotNil(target.apply(diagram, name: "Page 1", destination: .page))
        XCTAssertEqual(store.pages.last?.name, "Page 1 2")
        XCTAssertEqual(store.activePageIndex, 1)
        let imported = store.pages
        XCTAssertEqual(Set(imported.flatMap { $0.nodes.map(\.id) }).count, 28)
        XCTAssertNil(target.apply(diagram, name: "Missing", destination: .board))
        XCTAssertEqual(store.pages, imported)
        store.undo()
        XCTAssertEqual(store.pages, before)
        XCTAssertEqual(store.activePageIndex, 0)
        store.redo()
        XCTAssertEqual(store.pages, imported)
        XCTAssertEqual(store.activePageIndex, 1)
        let none = TerraformTarget(nil)
        XCTAssertNil(none.apply(diagram, name: "Project", destination: .page))
        XCTAssertNotNil(none.apply(diagram, name: "Project", destination: .document))
    }

    func testFileBoundariesErrorsAndPartialResults() throws {
        let single = try TerraformAnalysis.load(fixture("ThreeTier/network.tf"))
        XCTAssertEqual(single.input.fileCount, 1)
        XCTAssertFalse(single.input.graph.resources.contains { $0.type == "aws_instance" })
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = folder.appendingPathComponent("ignored.tfstate")
        try "resource \"other\" \"ignored\" {}".write(to: state, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try TerraformAnalysis.load(state))
        XCTAssertThrowsError(try TerraformAnalysis.load(folder))
        try "".write(to: folder.appendingPathComponent("empty.tf"), atomically: true, encoding: .utf8)
        try "@ ???".write(to: folder.appendingPathComponent("bad.tf"), atomically: true, encoding: .utf8)
        let invalid = try TerraformAnalysis.load(folder)
        XCTAssertEqual(invalid.input.fileCount, 2)
        let failed = try TerraformPreview(analysis: invalid, options: .init())
        XCTAssertFalse(failed.diagram.isUsable)
        let store = BoardStore()
        XCTAssertFalse(store.insertTerraformDiagram(failed.diagram, intoNewPage: true))
        XCTAssertFalse(store.isDirty || store.canUndo)
        let partial = try TerraformPreview(analysis: TerraformAnalysis.load(fixture("Cases/broken.tf")), options: .init())
        XCTAssertTrue(partial.diagram.isUsable)
        XCTAssertTrue(partial.notices.contains { $0.text.contains("syntax") })
        XCTAssertEqual(partial.unsupportedTypes, 1)
        let sensitive = try TerraformPreview(analysis: TerraformAnalysis.load(fixture("Cases/sensitive.tf")), options: .init())
        XCTAssertFalse(TerraformReceipt(sensitive).details.contains("fixture-"))
        XCTAssertFalse(String(describing: sensitive.notices).contains("fixture-"))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(sensitive.diagram.board), as: UTF8.self).contains("fixture-"))
    }

    func testOptionBindingDoesNotPublishNestedPreviewChanges() async throws {
        let store = BoardStore()
        let session = TerraformSession(target: TerraformTarget(store))
        session.read(try fixture())
        for _ in 0..<200 where session.preview == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(session.preview)

        var publications = 0
        let observation = session.objectWillChange.sink { publications += 1 }
        session.options.mode = .dependency
        XCTAssertEqual(publications, 1, "Only the options binding should publish synchronously")
        XCTAssertNil(session.preview)
        XCTAssertNil(session.progress)
        observation.cancel()

        session.cancel()
        await Task.yield()
        XCTAssertNil(session.progress)
        XCTAssertNil(session.preview)
    }

    func testCancellationAndStaleGeneration() async throws {
        let store = BoardStore()
        let session = TerraformSession(target: TerraformTarget(store))
        XCTAssertEqual(session.destination, .document)
        let before = store.board
        session.read(try fixture())
        session.cancel()
        XCTAssertNil(session.preview)
        session.read(try fixture())
        for _ in 0..<200 where session.preview == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.preview?.components, 7)
        session.options.includeSecurityGroups = true
        session.options.mode = .dependency
        XCTAssertNil(session.preview)
        for _ in 0..<200 where session.preview == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.preview?.diagram.board.nodes.count, 23)
        session.options.includeIAM = true
        session.cancel()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(session.preview)
        XCTAssertNil(session.analysis)
        XCTAssertEqual(store.board, before)
        XCTAssertFalse(store.isDirty)
    }

    /// Opt-in, offscreen AppKit snapshots of the same views used in the application.
    func testImportSnapshots() async throws {
        guard let path = ProcessInfo.processInfo.environment["TERRAFORM_UI_SAMPLES"] else { return }
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: path)
        let store = BoardStore()
        let session = TerraformSession(target: TerraformTarget(store))
        session.read(try fixture())
        for _ in 0..<500 where session.preview == nil { try await Task.sleep(for: .milliseconds(10)) }
        let preview = try XCTUnwrap(session.preview)
        func capture<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false,
                              configure: () -> Void = {}) async throws {
            let root = view.frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: root)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            configure()
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: output.appendingPathComponent(name + ".png"))
        }
        let sheet = TerraformImportSheet(model: session, choose: {}, cancel: {}, apply: {})
        let size = CGSize(width: 760, height: 540)
        try await capture(sheet, size: size, name: "Preview")
        try await capture(sheet, size: size, name: "Dark", dark: true)
        try await capture(sheet, size: size, name: "Advanced") { session.advanced = true }
        session.advanced = false
        try await capture(sheet, size: size, name: "Diagnostics") { session.diagnostics = true }
        let imported = try XCTUnwrap(session.target.apply(preview.diagram, name: "ThreeTier", destination: .document))
        imported.terraformReceipt = TerraformReceipt(preview)
        try await capture(CanvasWorkspaceView().environmentObject(imported),
                          size: CGSize(width: 1080, height: 760), name: "Canvas") {
            imported.zoomToSelection(padding: 32)
        }
    }
}
