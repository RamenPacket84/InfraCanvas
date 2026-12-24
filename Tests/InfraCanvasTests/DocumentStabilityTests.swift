import AppKit
import XCTest
@testable import InfraCanvas

@MainActor
final class DocumentStabilityTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".infracanvas")
    }

    private func node(_ name: String) -> DiagramNode {
        DiagramNode(title: name, subtitle: "", symbolName: "server.rack", x: 0, y: 0,
                    width: 180, height: 92, tint: .blue, category: .device)
    }

    private func sample() -> Board {
        let a = node("A"), b = node("B")
        return Board(name: "Example", nodes: [a, b],
                     edges: [DiagramEdge(sourceNodeID: a.id, targetNodeID: b.id, label: "Connection")],
                     groups: [DiagramGroup(name: "Pair", nodeIDs: [a.id, b.id])])
    }

    private func checkFailure(_ expected: BoardDocumentValidator.Failure,
                              edit: (inout BoardDocument) -> Void) {
        var document = BoardDocument(board: sample())
        edit(&document)
        XCTAssertThrowsError(try BoardDocumentValidator.validate(document)) {
            XCTAssertEqual($0 as? BoardDocumentValidator.Failure, expected)
        }
    }

    func testRejectsDuplicateIDsAndBrokenReferences() {
        checkFailure(.duplicateNode) { $0.board.nodes.append($0.board.nodes[0]) }
        checkFailure(.duplicateEdge) { $0.board.edges.append($0.board.edges[0]) }
        checkFailure(.duplicateGroup) { $0.board.groups.append($0.board.groups[0]) }
        checkFailure(.duplicateField) {
            let field = NodeMetadataField(key: "Key", value: "Value")
            $0.board.nodes[0].metadata = [field, field]
        }
        checkFailure(.invalidEndpoint) { $0.board.edges[0].sourceNodeID = UUID() }
        checkFailure(.invalidEndpoint) { $0.board.edges[0].targetNodeID = UUID() }
        checkFailure(.invalidGroup) { $0.board.groups[0].nodeIDs.insert(UUID()) }
        checkFailure(.invalidGroup) { $0.board.groups[0].nodeIDs.removeAll() }
        checkFailure(.duplicatePage) {
            let page = BoardPage(from: $0.board)
            $0.pages = [page, page]
        }
    }

    func testRejectsInvalidGeometryAndDocumentIndexes() {
        checkFailure(.invalidGeometry) { $0.board.nodes[0].width = 0 }
        checkFailure(.invalidGeometry) { $0.board.nodes[0].height = -1 }
        checkFailure(.invalidGeometry) { $0.board.nodes[0].x = .nan }
        checkFailure(.invalidGeometry) { $0.board.nodes[0].y = .infinity }
        checkFailure(.invalidGeometry) {
            $0.board.nodes[0].x = .greatestFiniteMagnitude
            $0.board.nodes[0].width = .greatestFiniteMagnitude
        }
        checkFailure(.invalidRoute) {
            $0.board.edges[0].manualRoute = ManualConnectorRoute(sourceSide: .left, targetSide: .right,
                waypoints: [DiagramPoint(CGPoint(x: CGFloat.infinity, y: 20))])
        }
        checkFailure(.invalidVersion) { $0.schemaVersion = 0 }
        checkFailure(.invalidPage) { $0.activePageIndex = -1 }
        checkFailure(.invalidPage) {
            $0.pages = [BoardPage(from: $0.board)]
            $0.activePageIndex = 1
        }
    }

    func testMalformedInactivePageLeavesOpenDocumentAndHistoryIntact() throws {
        let store = BoardStore(board: sample())
        let original = temporaryURL(), broken = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: original)
            try? FileManager.default.removeItem(at: broken)
        }
        try store.save(to: original)
        store.addPage(named: "Editing")
        store.addNode(from: .defaultTemplate)
        let board = store.board
        let pages = store.pages
        let selected = store.selectedNodeIDs
        let session = store.documentSession
        let good = sample()
        var bad = BoardPage(from: sample())
        bad.nodes.append(bad.nodes[0])
        let document = BoardDocument(board: good, pages: [BoardPage(from: good), bad], activePageIndex: 0)
        try JSONEncoder().encode(document).write(to: broken)
        XCTAssertThrowsError(try store.load(from: broken)) {
            XCTAssertEqual($0 as? BoardDocumentValidator.Failure, .duplicateNode)
        }
        try Data("{".utf8).write(to: broken)
        XCTAssertThrowsError(try store.load(from: broken)) {
            XCTAssertEqual($0 as? BoardDocumentValidator.Failure, .unreadable)
        }
        XCTAssertEqual(store.pages, pages)
        XCTAssertEqual(store.board, board)
        XCTAssertEqual(store.fileURL, original)
        XCTAssertEqual(store.activePageIndex, 1)
        XCTAssertEqual(store.selectedNodeIDs, selected)
        XCTAssertEqual(store.documentSession, session)
        XCTAssertTrue(store.isDirty)
        store.undo()
        XCTAssertTrue(store.board.nodes.isEmpty)
    }

    func testSaveRejectsInvalidContentBeforeReplacingFile() throws {
        let file = temporaryURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let store = BoardStore(board: sample())
        try store.save(to: file)
        let original = try Data(contentsOf: file)
        store.board.nodes[0].width = 0
        XCTAssertThrowsError(try store.save(to: file))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testRepeatedIDsOnDifferentPagesRemainValid() throws {
        let store = BoardStore(board: sample())
        store.duplicateActivePage()
        let file = temporaryURL()
        defer { try? FileManager.default.removeItem(at: file) }
        try store.save(to: file)
        let reopened = BoardStore()
        try reopened.load(from: file)
        XCTAssertEqual(reopened.pages, store.pages)
        XCTAssertEqual(reopened.pages[0].nodes, reopened.pages[1].nodes)
        XCTAssertNotEqual(reopened.pages[0].id, reopened.pages[1].id)
    }

    func testFailedCutPreservesSelectionContentAndRedo() {
        let store = BoardStore(board: sample())
        store.selectAllNodes()
        let selected = store.selectedNodeIDs
        let board = store.board
        store.deleteSelection()
        store.undo()
        XCTAssertTrue(store.canRedo)
        XCTAssertThrowsError(try store.transferSelection(cutting: true) { data in
            XCTAssertFalse(data.isEmpty)
            return false
        })
        XCTAssertEqual(store.selectedNodeIDs, selected)
        XCTAssertEqual(store.board, board)
        XCTAssertFalse(store.isDirty)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.canRedo)
    }

    func testFailedEncodingNeverWritesClipboardOrDeletesNodes() {
        var board = sample()
        board.nodes[0].x = .nan
        let store = BoardStore(board: board)
        store.selectAllNodes()
        let selected = store.selectedNodeIDs
        XCTAssertThrowsError(try store.transferSelection(cutting: true) { _ in
            XCTFail("Write must not run after an encoding failure")
            return true
        })
        XCTAssertEqual(store.selectedNodeIDs, selected)
        XCTAssertEqual(store.board.nodes.map(\.id), board.nodes.map(\.id))
        XCTAssertEqual(store.board.edges, board.edges)
        XCTAssertFalse(store.canUndo || store.isDirty)
    }

    func testCutRestoresWholeSelectionInOneUndo() {
        let board = sample()
        let store = BoardStore(board: board)
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        store.selectAllNodes()
        store.cutSelection(to: clipboard)
        XCTAssertTrue(store.board.nodes.isEmpty && store.board.edges.isEmpty && store.board.groups.isEmpty)
        XCTAssertTrue(store.canPasteSelection(from: clipboard))
        store.undo()
        XCTAssertEqual(store.board, board)
        XCTAssertEqual(store.selectedNodeIDs.count, 2)
        XCTAssertFalse(store.isDirty || store.canUndo)
        store.redo()
        XCTAssertTrue(store.board.nodes.isEmpty)
    }

    func testDirtyStateIgnoresActivePageButIncludesOtherPageChanges() throws {
        let store = BoardStore(board: sample())
        let file = temporaryURL()
        defer { try? FileManager.default.removeItem(at: file) }
        store.addPage(named: "Second")
        try store.save(to: file)
        let pages = store.pages
        store.selectPage(at: 0)
        store.selectAllNodes()
        store.zoomToSelection()
        XCTAssertFalse(store.isDirty)
        store.addNode(from: .defaultTemplate)
        store.selectPage(at: 1)
        XCTAssertTrue(store.isDirty)
        store.undo()
        XCTAssertEqual(store.pages, pages)
        XCTAssertEqual(store.activePageIndex, 0)
        XCTAssertFalse(store.isDirty)
        store.redo()
        XCTAssertTrue(store.isDirty)
        store.undo()
        store.renamePage(at: 1, to: "Renamed")
        XCTAssertTrue(store.isDirty)
        store.undo()
        XCTAssertFalse(store.isDirty)
    }

    func testSaveAsKeepsDocumentIdentityAcrossUndoAndRedo() throws {
        let store = BoardStore()
        let file = temporaryURL()
        defer { try? FileManager.default.removeItem(at: file) }
        store.addNode(from: .defaultTemplate)
        try store.save(to: file, updatingBoardNameFromURL: true)
        let name = file.deletingPathExtension().lastPathComponent
        store.undo()
        XCTAssertEqual(store.board.name, name)
        XCTAssertEqual(store.fileURL, file)
        XCTAssertTrue(store.isDirty)
        store.redo()
        XCTAssertEqual(store.board.name, name)
        XCTAssertFalse(store.isDirty)
    }

    func testDeletingInactivePagesPreservesSelectionAndActivePage() {
        let pages = [BoardPage(name: "First"), BoardPage(from: sample()), BoardPage(name: "Last")]
        let store = BoardStore(board: .blank, pages: pages, activePageIndex: 1)
        store.selectAllNodes()
        let selected = store.selectedNodeIDs
        for index in [0, 2] {
            store.deletePage(at: index)
            XCTAssertEqual(store.board.id, pages[1].id)
            XCTAssertEqual(store.pages[store.activePageIndex].id, pages[1].id)
            XCTAssertEqual(store.selectedNodeIDs, selected)
            store.undo()
            XCTAssertEqual(store.pages, pages)
            XCTAssertEqual(store.activePageIndex, 1)
            XCTAssertEqual(store.selectedNodeIDs, selected)
            XCTAssertFalse(store.isDirty)
        }
    }

    func testDeletingActivePageChoosesNextThenPreviousAndProtectsLastPage() {
        let pages = [BoardPage(name: "First"), BoardPage(from: sample()), BoardPage(name: "Last")]
        let store = BoardStore(board: .blank, pages: pages, activePageIndex: 1)
        store.selectAllNodes()
        store.deletePage(at: 1)
        XCTAssertEqual(store.board.id, pages[2].id)
        XCTAssertTrue(store.selectedNodeIDs.isEmpty)
        store.undo()
        XCTAssertEqual(store.board.id, pages[1].id)
        XCTAssertEqual(store.selectedNodeIDs.count, 2)
        store.redo()
        XCTAssertEqual(store.board.id, pages[2].id)
        store.deletePage(at: 1)
        XCTAssertEqual(store.board.id, pages[0].id)
        store.deletePage(at: 0)
        XCTAssertEqual(store.pages, [pages[0]])
        store.undo()
        XCTAssertEqual(store.pages, [pages[0], pages[2]])
    }
}
