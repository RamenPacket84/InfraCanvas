import XCTest
import AppKit
@testable import InfraCanvas

@MainActor
final class BoardStoreTests: XCTestCase {
    func testDefaultBoardStoreStartsBlank() {
        let store = BoardStore()

        XCTAssertEqual(store.board.name, "Untitled Board")
        XCTAssertTrue(store.board.nodes.isEmpty)
        XCTAssertTrue(store.board.edges.isEmpty)
        XCTAssertTrue(store.board.groups.isEmpty)
        XCTAssertEqual(store.board.backgroundStyle, .grid)
        XCTAssertFalse(store.isDirty)
    }

    func testAddingNodeSelectsIt() {
        let store = BoardStore(board: Board(name: "Test", nodes: [], edges: []))

        store.addNode(from: ComponentTemplate.defaultTemplate)

        XCTAssertEqual(store.board.nodes.count, 1)
        XCTAssertEqual(store.selectedNodeID, store.board.nodes.first?.id)
        XCTAssertEqual(store.selectedNodeIDs, Set(store.board.nodes.map(\.id)))
    }

    func testMovingNodeScalesScreenDeltaByZoom() {
        let node = DiagramNode(
            title: "Node",
            subtitle: "Subtitle",
            symbolName: "square",
            x: 10,
            y: 20,
            width: 100,
            height: 80,
            tint: .blue,
            category: .service
        )
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        store.zoom = 2

        store.moveNode(node.id, byScreenDelta: CGSize(width: 20, height: 10))

        XCTAssertEqual(store.board.nodes[0].x, 20)
        XCTAssertEqual(store.board.nodes[0].y, 25)
    }

    func testMovingSelectedNodeMovesWholeSelection() {
        let first = testNode(title: "First", x: 10, y: 20)
        let second = testNode(title: "Second", x: 110, y: 120)
        let third = testNode(title: "Third", x: 300, y: 320)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: []))

        store.selectNodes([first.id, second.id])
        store.moveNode(first.id, byScreenDelta: CGSize(width: 40, height: 20))

        XCTAssertEqual(store.board.nodes[0].x, 50)
        XCTAssertEqual(store.board.nodes[0].y, 40)
        XCTAssertEqual(store.board.nodes[1].x, 150)
        XCTAssertEqual(store.board.nodes[1].y, 140)
        XCTAssertEqual(store.board.nodes[2].x, 300)
        XCTAssertEqual(store.board.nodes[2].y, 320)
    }

    func testDraggingWithSnapUsesOriginalPositionsAndSnapsPrimaryNode() {
        let first = testNode(title: "First", x: 10, y: 20)
        let second = testNode(title: "Second", x: 110, y: 120)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))
        let selectedIDs: Set<DiagramNode.ID> = [first.id, second.id]
        let originalPositions = store.positions(for: selectedIDs)

        store.moveNodes(selectedIDs, from: originalPositions, byScreenDelta: CGSize(width: 20, height: 20), snapToGrid: true)

        XCTAssertEqual(store.board.nodes[0].x, 32)
        XCTAssertEqual(store.board.nodes[0].y, 32)
        XCTAssertEqual(store.board.nodes[1].x, 132)
        XCTAssertEqual(store.board.nodes[1].y, 132)
    }

    func testDraggingCanBypassSnap() {
        let node = testNode(title: "Node", x: 10, y: 20)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        let selectedIDs: Set<DiagramNode.ID> = [node.id]
        let originalPositions = store.positions(for: selectedIDs)

        store.moveNodes(selectedIDs, from: originalPositions, byScreenDelta: CGSize(width: 20, height: 20), snapToGrid: false)

        XCTAssertEqual(store.board.nodes[0].x, 30)
        XCTAssertEqual(store.board.nodes[0].y, 40)
    }

    func testPanningUpdatesViewportOffsetWithoutDirtyingBoard() {
        let store = BoardStore(board: .blank)
        let originalOffset = store.viewportOffset

        store.pan(by: CGSize(width: 24, height: -12))

        XCTAssertEqual(store.viewportOffset.width, originalOffset.width + 24)
        XCTAssertEqual(store.viewportOffset.height, originalOffset.height - 12)
        XCTAssertFalse(store.isDirty)
    }

    func testZoomAnchoredAtPointKeepsWorldPointUnderPointer() {
        let store = BoardStore(board: .blank)
        store.viewportOffset = CGSize(width: 40, height: 40)
        let anchor = CGPoint(x: 240, y: 160)
        let worldPointBeforeZoom = CGPoint(
            x: (anchor.x - store.viewportOffset.width) / store.zoom,
            y: (anchor.y - store.viewportOffset.height) / store.zoom
        )

        store.setZoom(1.5, anchoredAt: anchor)

        let worldPointAfterZoom = CGPoint(
            x: (anchor.x - store.viewportOffset.width) / store.zoom,
            y: (anchor.y - store.viewportOffset.height) / store.zoom
        )
        XCTAssertEqual(worldPointAfterZoom.x, worldPointBeforeZoom.x, accuracy: 0.0001)
        XCTAssertEqual(worldPointAfterZoom.y, worldPointBeforeZoom.y, accuracy: 0.0001)
        XCTAssertFalse(store.isDirty)
    }

    func testResizingNodeScalesScreenDeltaByZoom() {
        let node = testNode(title: "Node", width: 180, height: 92)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        store.zoom = 2

        store.resizeNode(node.id, from: node.size, byScreenDelta: CGSize(width: 80, height: 56), snapToGrid: false)

        XCTAssertEqual(store.board.nodes[0].width, 220)
        XCTAssertEqual(store.board.nodes[0].height, 120)
        XCTAssertTrue(store.isDirty)
    }

    func testResizingNodeClampsToMinimumSize() {
        let node = testNode(title: "Node", width: 180, height: 92)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.resizeNode(node.id, to: CGSize(width: 40, height: 30), snapToGrid: false)

        XCTAssertEqual(store.board.nodes[0].width, store.minimumNodeWidth)
        XCTAssertEqual(store.board.nodes[0].height, store.minimumNodeHeight)
    }

    func testResizingNodeCanSnapToGrid() {
        let node = testNode(title: "Node", width: 180, height: 92)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.resizeNode(node.id, to: CGSize(width: 205, height: 136), snapToGrid: true)

        XCTAssertEqual(store.board.nodes[0].width, 192)
        XCTAssertEqual(store.board.nodes[0].height, 128)
    }

    func testResizingNodeCanPreserveAspectRatio() {
        let node = testNode(title: "Node", width: 180, height: 90)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.resizeNode(node.id, to: CGSize(width: 260, height: 100), from: node.size, preserveAspectRatio: true, snapToGrid: false)

        XCTAssertEqual(store.board.nodes[0].width, 260)
        XCTAssertEqual(store.board.nodes[0].height, 130)
    }

    func testUndoRedoResizingNodeTreatsDragAsOneAction() {
        let node = testNode(title: "Node", width: 180, height: 92)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.selectNode(node.id)
        store.beginUndoableAction()
        store.resizeNode(node.id, from: node.size, byScreenDelta: CGSize(width: 20, height: 20), snapToGrid: false, registerUndo: false)
        store.resizeNode(node.id, from: node.size, byScreenDelta: CGSize(width: 60, height: 52), snapToGrid: false, registerUndo: false)

        XCTAssertEqual(store.board.nodes[0].width, 240)
        XCTAssertEqual(store.board.nodes[0].height, 144)

        store.undo()

        XCTAssertEqual(store.board.nodes[0].width, 180)
        XCTAssertEqual(store.board.nodes[0].height, 92)
        XCTAssertEqual(store.selectedNodeIDs, [node.id])

        store.redo()

        XCTAssertEqual(store.board.nodes[0].width, 240)
        XCTAssertEqual(store.board.nodes[0].height, 144)
    }

    func testUndoRedoBackgroundStyleChange() {
        let store = BoardStore(board: .blank)

        store.setBackgroundStyle(.solid)

        XCTAssertEqual(store.board.backgroundStyle, .solid)

        store.undo()

        XCTAssertEqual(store.board.backgroundStyle, .grid)

        store.redo()

        XCTAssertEqual(store.board.backgroundStyle, .solid)
    }

    func testNudgingSelectionSupportsFineAndGridSteps() {
        let node = testNode(title: "Node", x: 10, y: 20)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.selectNode(node.id)
        store.nudgeSelection(.right, fine: true)
        store.nudgeSelection(.down)

        XCTAssertEqual(store.board.nodes[0].x, 11)
        XCTAssertEqual(store.board.nodes[0].y, -12)

        store.nudgeSelection(.up)
        XCTAssertEqual(store.board.nodes[0].y, 20)
    }

    func testInspectorTypingPreservesEarlierUndoHistory() {
        let node = testNode(title: "Node", x: 10, y: 20)
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        store.selectNode(node.id)
        store.moveNodes([node.id], byWorldDelta: CGSize(width: 32, height: 0))

        for count in 1...150 {
            store.updateSelectedNode(
                notes: String(repeating: "x", count: count),
                inspectorTextEdit: .node(node.id, .notes)
            )
        }

        store.undo()
        XCTAssertEqual(store.board.nodes[0].notes, "")
        XCTAssertEqual(store.board.nodes[0].x, 42)

        store.undo()
        XCTAssertEqual(store.board.nodes[0].x, 10)
    }

    func testInspectorTextEditsSplitWhenFocusEnds() {
        let node = testNode(title: "Node")
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        store.selectNode(node.id)

        store.updateSelectedNode(title: "First", inspectorTextEdit: .node(node.id, .title))
        store.updateSelectedNode(title: "First edit", inspectorTextEdit: .node(node.id, .title))
        store.endInspectorTextEditing()
        store.updateSelectedNode(title: "Second edit", inspectorTextEdit: .node(node.id, .title))

        store.undo()
        XCTAssertEqual(store.board.nodes[0].title, "First edit")
        store.undo()
        XCTAssertEqual(store.board.nodes[0].title, "Node")
    }

    func testSavingSplitsInspectorTextUndoAction() throws {
        let node = testNode(title: "Node")
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }
        store.selectNode(node.id)

        store.updateSelectedNode(title: "Before save", inspectorTextEdit: .node(node.id, .title))
        try store.save(to: url)
        store.updateSelectedNode(title: "After save", inspectorTextEdit: .node(node.id, .title))

        store.undo()
        XCTAssertEqual(store.board.nodes[0].title, "Before save")
        XCTAssertFalse(store.isDirty)
    }

    func testLayerOrderingMovesSelectedNodes() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second")
        let third = testNode(title: "Third")
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: []))

        store.selectNode(first.id)
        store.bringSelectionForward()
        XCTAssertEqual(store.board.nodes.map(\.id), [second.id, first.id, third.id])

        store.bringSelectionToFront()
        XCTAssertEqual(store.board.nodes.map(\.id), [second.id, third.id, first.id])

        store.sendSelectionBackward()
        XCTAssertEqual(store.board.nodes.map(\.id), [second.id, first.id, third.id])

        store.sendSelectionToBack()
        XCTAssertEqual(store.board.nodes.map(\.id), [first.id, second.id, third.id])
    }

    func testBoardIdentifiesConnectorEndpointNodesForRedraw() {
        let boundary = testNode(title: "Network", width: 420, height: 260)
        let source = testNode(title: "Source", x: 80, y: 80)
        let target = testNode(title: "Target", x: 280, y: 80)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "routes")
        let board = Board(name: "Test", nodes: [boundary, source, target], edges: [edge])

        XCTAssertEqual(board.connectorEndpointNodeIDs, [source.id, target.id])
        XCTAssertFalse(board.connectorEndpointNodeIDs.contains(boundary.id))
    }

    func testTogglingNodeSelection() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second")
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))

        store.toggleNodeSelection(first.id)
        store.toggleNodeSelection(second.id)

        XCTAssertEqual(store.selectedNodeIDs, [first.id, second.id])
        XCTAssertTrue(store.hasMultipleSelectedNodes)

        store.toggleNodeSelection(first.id)

        XCTAssertEqual(store.selectedNodeIDs, [second.id])
    }

    func testDeletingMultipleSelectedNodesRemovesRelatedEdges() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second")
        let third = testNode(title: "Third")
        let firstEdge = DiagramEdge(sourceNodeID: first.id, targetNodeID: third.id, label: "first")
        let secondEdge = DiagramEdge(sourceNodeID: second.id, targetNodeID: third.id, label: "second")
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: [firstEdge, secondEdge]))

        store.selectNodes([first.id, second.id])
        store.deleteSelection()

        XCTAssertEqual(store.board.nodes.map(\.id), [third.id])
        XCTAssertTrue(store.board.edges.isEmpty)
        XCTAssertTrue(store.selectedNodeIDs.isEmpty)
    }

    func testAligningSelectedNodesLeft() {
        let first = testNode(title: "First", x: 30)
        let second = testNode(title: "Second", x: 120)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))

        store.selectNodes([first.id, second.id])
        store.alignSelectedNodes(.left)

        XCTAssertEqual(store.board.nodes[0].x, 30)
        XCTAssertEqual(store.board.nodes[1].x, 30)
        XCTAssertTrue(store.isDirty)
    }

    func testDistributingSelectedNodesHorizontally() {
        let first = testNode(title: "First", x: 10)
        let second = testNode(title: "Second", x: 90)
        let third = testNode(title: "Third", x: 210)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: []))

        store.selectNodes([first.id, second.id, third.id])
        store.distributeSelectedNodes(.horizontal)

        XCTAssertEqual(store.board.nodes[0].x, 10)
        XCTAssertEqual(store.board.nodes[1].x, 110)
        XCTAssertEqual(store.board.nodes[2].x, 210)
    }

    func testComponentCatalogHasTemplatesForEveryCategory() {
        for category in ComponentCategory.allCases {
            XCTAssertFalse(
                ComponentTemplate.library.filter { $0.category == category }.isEmpty,
                "\(category.rawValue) should have at least one template"
            )
        }
    }

    func testComponentCatalogTitlesAreUniqueWithinEachCategory() {
        for category in ComponentCategory.allCases {
            let titles = ComponentTemplate.library
                .filter { $0.category == category }
                .map(\.title)
            XCTAssertEqual(Set(titles).count, titles.count, "\(category.rawValue) has duplicate template titles")
        }
    }

    func testComponentCatalogSymbolsAreAvailable() {
        for template in ComponentTemplate.library {
            XCTAssertNotNil(
                NSImage(systemSymbolName: template.symbolName, accessibilityDescription: nil),
                "\(template.title) uses missing symbol \(template.symbolName)"
            )
        }
    }

    func testSymbolCatalogFallsBackForUnavailableSymbols() {
        let unavailableSymbol = "not.a.real.sf.symbol.\(UUID().uuidString)"

        XCTAssertEqual(SymbolCatalog.resolvedName(unavailableSymbol), SymbolCatalog.fallbackSymbolName)
        XCTAssertNotNil(SymbolCatalog.image(named: unavailableSymbol))
    }

    func testStarterSolutionMapIsComprehensiveAndGrouped() {
        let board = Board.starterSolutionMap

        XCTAssertGreaterThanOrEqual(board.nodes.count, 12)
        XCTAssertGreaterThanOrEqual(board.edges.count, 12)
        XCTAssertGreaterThanOrEqual(board.groups.count, 4)
        XCTAssertTrue(board.groups.allSatisfy { $0.nodeIDs.count >= 2 })
    }

    func testGroupingSelectedNodesCreatesPersistentGroup() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second")
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))

        store.selectNodes([first.id, second.id])
        store.groupSelectedNodes()

        XCTAssertEqual(store.board.groups.count, 1)
        XCTAssertEqual(store.board.groups[0].nodeIDs, [first.id, second.id])
        XCTAssertEqual(store.selectedGroupID, store.board.groups[0].id)
        XCTAssertTrue(store.isDirty)
    }

    func testSelectingGroupedNodeSelectsWholeGroup() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second")
        let group = DiagramGroup(name: "Group", nodeIDs: [first.id, second.id])
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: [], groups: [group]))

        store.selectNode(first.id)

        XCTAssertEqual(store.selectedGroupID, group.id)
        XCTAssertEqual(store.selectedNodeIDs, [first.id, second.id])
    }

    func testMovingGroupedNodeMovesWholeGroup() {
        let first = testNode(title: "First", x: 10, y: 20)
        let second = testNode(title: "Second", x: 100, y: 120)
        let group = DiagramGroup(name: "Group", nodeIDs: [first.id, second.id])
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: [], groups: [group]))

        store.moveNode(first.id, byScreenDelta: CGSize(width: 20, height: 30))

        XCTAssertEqual(store.board.nodes[0].x, 30)
        XCTAssertEqual(store.board.nodes[0].y, 50)
        XCTAssertEqual(store.board.nodes[1].x, 120)
        XCTAssertEqual(store.board.nodes[1].y, 150)
    }

    func testMovingGroupedNodeInMixedSelectionMovesAllSelectedNodes() {
        let first = testNode(title: "First", x: 10, y: 20)
        let second = testNode(title: "Second", x: 100, y: 120)
        let third = testNode(title: "Third", x: 300, y: 320)
        let group = DiagramGroup(name: "Group", nodeIDs: [first.id, second.id])
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: [], groups: [group]))

        store.selectNodes([first.id, second.id, third.id])
        store.moveNode(first.id, byScreenDelta: CGSize(width: 20, height: 30))

        XCTAssertEqual(store.board.nodes[0].x, 30)
        XCTAssertEqual(store.board.nodes[1].x, 120)
        XCTAssertEqual(store.board.nodes[2].x, 320)
    }


    func testUngroupSelectionKeepsNodesSelected() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second")
        let group = DiagramGroup(name: "Group", nodeIDs: [first.id, second.id])
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: [], groups: [group]))

        store.selectGroup(group.id)
        store.ungroupSelection()

        XCTAssertTrue(store.board.groups.isEmpty)
        XCTAssertNil(store.selectedGroupID)
        XCTAssertEqual(store.selectedNodeIDs, [first.id, second.id])
    }

    func testDuplicatingGroupPreservesInternalEdgesAndCreatesNewGroup() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 140)
        let edge = DiagramEdge(sourceNodeID: first.id, targetNodeID: second.id, label: "inside")
        let group = DiagramGroup(name: "Group", nodeIDs: [first.id, second.id])
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: [edge], groups: [group]))

        store.selectGroup(group.id)
        store.duplicateSelection()

        XCTAssertEqual(store.board.nodes.count, 4)
        XCTAssertEqual(store.board.edges.count, 2)
        XCTAssertEqual(store.board.groups.count, 2)
        XCTAssertEqual(store.board.groups[1].nodeIDs.count, 2)
        XCTAssertEqual(store.selectedGroupID, store.board.groups[1].id)
    }

    func testCopyPasteSelectionPreservesInternalConnectors() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 140)
        let outside = testNode(title: "Outside", x: 320)
        let internalEdge = DiagramEdge(sourceNodeID: first.id, targetNodeID: second.id, label: "inside")
        let externalEdge = DiagramEdge(sourceNodeID: second.id, targetNodeID: outside.id, label: "outside")
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, outside], edges: [internalEdge, externalEdge]))
        let pasteboard = NSPasteboard.withUniqueName()

        store.selectNodes([first.id, second.id])
        store.copySelection(to: pasteboard)
        store.pasteSelection(from: pasteboard)

        XCTAssertEqual(store.board.nodes.count, 5)
        XCTAssertEqual(store.board.edges.count, 3)
        XCTAssertEqual(store.selectedNodeIDs.count, 2)

        let pastedEdge = store.board.edges.last
        XCTAssertEqual(pastedEdge?.label, "inside")
        XCTAssertTrue(store.selectedNodeIDs.contains(pastedEdge?.sourceNodeID ?? UUID()))
        XCTAssertTrue(store.selectedNodeIDs.contains(pastedEdge?.targetNodeID ?? UUID()))
    }

    func testCopyPasteGroupPreservesGroupSelection() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 140)
        let group = DiagramGroup(name: "Grouped Pattern", nodeIDs: [first.id, second.id])
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: [], groups: [group]))
        let pasteboard = NSPasteboard.withUniqueName()

        store.selectGroup(group.id)
        store.copySelection(to: pasteboard)
        store.pasteSelection(from: pasteboard)

        XCTAssertEqual(store.board.nodes.count, 4)
        XCTAssertEqual(store.board.groups.count, 2)
        XCTAssertEqual(store.board.groups[1].name, "Grouped Pattern")
        XCTAssertEqual(store.selectedGroupID, store.board.groups[1].id)
        XCTAssertEqual(store.selectedNodeIDs, store.board.groups[1].nodeIDs)
    }

    func testCutSelectionCopiesAndDeletesOriginalNodes() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 140)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))
        let pasteboard = NSPasteboard.withUniqueName()

        store.selectNode(first.id)
        store.cutSelection(to: pasteboard)

        XCTAssertEqual(store.board.nodes.map(\.id), [second.id])
        XCTAssertTrue(store.selectedNodeIDs.isEmpty)
        XCTAssertTrue(store.canPasteSelection(from: pasteboard))
    }

    func testPasteSelectionAtWorldPointPlacesPayloadOriginThere() {
        let first = testNode(title: "First", x: 50, y: 60)
        let second = testNode(title: "Second", x: 180, y: 220)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))
        let pasteboard = NSPasteboard.withUniqueName()

        store.selectNodes([first.id, second.id])
        store.copySelection(to: pasteboard)
        store.pasteSelection(from: pasteboard, atWorldPoint: CGPoint(x: 300, y: 400))

        let pastedNodes = store.board.nodes.suffix(2)
        XCTAssertEqual(pastedNodes.first?.x, 300)
        XCTAssertEqual(pastedNodes.first?.y, 400)
        XCTAssertEqual(pastedNodes.last?.x, 430)
        XCTAssertEqual(pastedNodes.last?.y, 560)
    }

    func testConnectClickCreatesEdgeAndSelectsIt() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: []))

        store.handleConnectClick(on: source.id)
        store.handleConnectClick(on: target.id)

        XCTAssertEqual(store.board.edges.count, 1)
        XCTAssertEqual(store.board.edges[0].sourceNodeID, source.id)
        XCTAssertEqual(store.board.edges[0].targetNodeID, target.id)
        XCTAssertEqual(store.board.edges[0].style, .orthogonal)
        XCTAssertEqual(store.selectedEdgeID, store.board.edges[0].id)
        XCTAssertNil(store.connectionSourceNodeID)
        XCTAssertEqual(store.activeTool, .select)
    }

    func testConnectClickUsesActiveConnectorKind() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: []))
        store.activeConnectorKind = .ethernet

        store.handleConnectClick(on: source.id)
        store.handleConnectClick(on: target.id)

        XCTAssertEqual(store.board.edges.count, 1)
        XCTAssertEqual(store.board.edges[0].kind, .ethernet)
    }

    func testConnectClickSelectsExistingEdgeInsteadOfDuplicatingIt() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "existing")
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.handleConnectClick(on: source.id)
        store.handleConnectClick(on: target.id)

        XCTAssertEqual(store.board.edges.count, 1)
        XCTAssertEqual(store.selectedEdgeID, edge.id)
        XCTAssertEqual(store.activeTool, .select)
    }

    func testConnectingSelectedNodesCreatesEdgeBetweenAnyComponents() {
        let firstNote = DiagramNode(title: "Note", subtitle: "First idea", symbolName: "note.text", x: 10, y: 20, width: 180, height: 92, tint: .gray, category: .general)
        let secondNote = DiagramNode(title: "Note", subtitle: "Second idea", symbolName: "note.text", x: 240, y: 20, width: 180, height: 92, tint: .gray, category: .general)
        let store = BoardStore(board: Board(name: "Test", nodes: [firstNote, secondNote], edges: []))
        store.activeConnectorKind = .fiber

        store.selectNodes([firstNote.id, secondNote.id])
        store.connectSelectedNodes()

        XCTAssertEqual(store.board.edges.count, 1)
        XCTAssertEqual(store.board.edges[0].sourceNodeID, firstNote.id)
        XCTAssertEqual(store.board.edges[0].targetNodeID, secondNote.id)
        XCTAssertEqual(store.board.edges[0].style, .orthogonal)
        XCTAssertEqual(store.board.edges[0].kind, .fiber)
        XCTAssertEqual(store.selectedEdgeID, store.board.edges[0].id)
        XCTAssertEqual(store.activeTool, .select)
        XCTAssertTrue(store.isDirty)
    }

    func testConnectingSelectedNodesCanCreateStraightConnectorWhenRequested() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 220)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))

        store.selectNodes([first.id, second.id])
        store.connectSelectedNodes(style: .straight)

        XCTAssertEqual(store.board.edges.count, 1)
        XCTAssertEqual(store.board.edges[0].style, .straight)
    }

    func testConnectingSelectedNodesCanCreateTypedConnectorWhenRequested() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 220)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))
        store.activeConnectorKind = .fiber

        store.selectNodes([first.id, second.id])
        store.connectSelectedNodes(kind: .wifi)

        XCTAssertEqual(store.board.edges.count, 1)
        XCTAssertEqual(store.board.edges[0].kind, .wifi)
    }

    func testChangingActiveConnectorKindDoesNotDirtyBoard() {
        let store = BoardStore(board: Board(name: "Test", nodes: [], edges: []))

        store.activeConnectorKind = .vpn

        XCTAssertEqual(store.activeConnectorKind, .vpn)
        XCTAssertFalse(store.isDirty)
    }

    func testConnectingSelectedNodesSelectsExistingEdgeInsteadOfDuplicatingIt() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 220)
        let edge = DiagramEdge(sourceNodeID: first.id, targetNodeID: second.id, label: "existing")
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: [edge]))

        store.selectNodes([first.id, second.id])
        store.connectSelectedNodes()

        XCTAssertEqual(store.board.edges, [edge])
        XCTAssertEqual(store.selectedEdgeID, edge.id)
    }

    func testUpdatingConnectorStyleMarksBoardDirty() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "relates to")
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.updateEdge(edge.id, style: .orthogonal)

        XCTAssertEqual(store.board.edges[0].style, .orthogonal)
        XCTAssertTrue(store.isDirty)
    }

    func testUpdatingConnectorKindMarksBoardDirty() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "relates to")
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.updateEdge(edge.id, kind: .ethernet)

        XCTAssertEqual(store.board.edges[0].kind, .ethernet)
        XCTAssertTrue(store.isDirty)
    }

    func testUpdatingConnectorLabelVisibilityMarksBoardDirty() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "relates to")
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.updateEdge(edge.id, showsLabel: false)

        XCTAssertFalse(store.board.edges[0].showsLabel)
        XCTAssertTrue(store.isDirty)
    }

    func testMovingManualConnectorWaypointSupportsUndo() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let route = ManualConnectorRoute(
            sourceSide: .right,
            targetSide: .left,
            waypoints: [DiagramPoint(CGPoint(x: 160, y: 160))]
        )
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "routes", style: .orthogonal, manualRoute: route)
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.moveManualWaypoint(for: edge.id, at: 0, to: CGPoint(x: 208, y: 190), snapToGrid: true)

        XCTAssertEqual(store.board.edges[0].manualRoute?.waypoints[0].point, CGPoint(x: 224, y: 192))
        XCTAssertTrue(store.isDirty)

        store.undo()

        XCTAssertEqual(store.board.edges[0].manualRoute, route)
    }

    func testStartConnectionFromNodeArmsConnectTool() {
        let node = testNode(title: "Source")
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.startConnection(from: node.id)

        XCTAssertEqual(store.activeTool, .connect)
        XCTAssertEqual(store.connectionSourceNodeID, node.id)
        XCTAssertEqual(store.selectedNodeIDs, [node.id])
        XCTAssertEqual(store.selectedNodeID, node.id)
    }

    func testDeletingSelectedEdgeKeepsNodes() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "depends on")
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.selectEdge(edge.id)
        store.deleteSelection()

        XCTAssertEqual(store.board.nodes.count, 2)
        XCTAssertTrue(store.board.edges.isEmpty)
        XCTAssertNil(store.selectedEdgeID)
    }

    func testEditingMarksBoardDirty() {
        let node = testNode(title: "Original")
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))

        store.selectNode(node.id)
        store.updateSelectedNode(title: "Updated")

        XCTAssertTrue(store.isDirty)
    }

    func testEditingNodeNotesStoresParagraphAndMarksBoardDirty() {
        let node = testNode(title: "Note")
        let store = BoardStore(board: Board(name: "Test", nodes: [node], edges: []))
        let notes = "This is a longer paragraph explaining why this note exists.\nIt can include multiple lines of context."

        store.selectNode(node.id)
        store.updateSelectedNode(notes: notes)

        XCTAssertEqual(store.board.nodes[0].notes, notes)
        XCTAssertTrue(store.isDirty)
    }

    func testChangingBackgroundStyleMarksBoardDirty() {
        let store = BoardStore(board: .blank)

        store.setBackgroundStyle(.solid)

        XCTAssertEqual(store.board.backgroundStyle, .solid)
        XCTAssertTrue(store.isDirty)
    }

    func testUndoRedoAddingNodeRestoresBoardAndSelection() {
        let store = BoardStore(board: Board(name: "Test", nodes: [], edges: []))
        let initialBoard = store.board

        store.addNode(from: ComponentTemplate.defaultTemplate)

        XCTAssertTrue(store.canUndo)
        XCTAssertFalse(store.canRedo)
        XCTAssertEqual(store.board.nodes.count, 1)

        store.undo()

        XCTAssertEqual(store.board, initialBoard)
        XCTAssertTrue(store.board.nodes.isEmpty)
        XCTAssertFalse(store.isDirty)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.canRedo)

        store.redo()

        XCTAssertEqual(store.board.nodes.count, 1)
        XCTAssertEqual(store.selectedNodeIDs, Set(store.board.nodes.map(\.id)))
        XCTAssertTrue(store.isDirty)
        XCTAssertTrue(store.canUndo)
        XCTAssertFalse(store.canRedo)
    }

    func testUndoRedoMovingSelectionTreatsDragAsOneAction() {
        let first = testNode(title: "First", x: 10, y: 20)
        let second = testNode(title: "Second", x: 110, y: 120)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))
        let selectedIDs: Set<DiagramNode.ID> = [first.id, second.id]
        let originalPositions = store.positions(for: selectedIDs)

        store.selectNodes(selectedIDs)
        store.beginUndoableAction()
        store.moveNodes(selectedIDs, from: originalPositions, byScreenDelta: CGSize(width: 20, height: 20), snapToGrid: false, registerUndo: false)
        store.moveNodes(selectedIDs, from: originalPositions, byScreenDelta: CGSize(width: 60, height: 40), snapToGrid: false, registerUndo: false)

        XCTAssertEqual(store.board.nodes[0].x, 70)
        XCTAssertEqual(store.board.nodes[0].y, 60)
        XCTAssertEqual(store.board.nodes[1].x, 170)
        XCTAssertEqual(store.board.nodes[1].y, 160)

        store.undo()

        XCTAssertEqual(store.board.nodes[0].x, 10)
        XCTAssertEqual(store.board.nodes[0].y, 20)
        XCTAssertEqual(store.board.nodes[1].x, 110)
        XCTAssertEqual(store.board.nodes[1].y, 120)
        XCTAssertEqual(store.selectedNodeIDs, selectedIDs)

        store.redo()

        XCTAssertEqual(store.board.nodes[0].x, 70)
        XCTAssertEqual(store.board.nodes[0].y, 60)
        XCTAssertEqual(store.board.nodes[1].x, 170)
        XCTAssertEqual(store.board.nodes[1].y, 160)
    }

    func testUndoRedoDeletingSelectionRestoresRelatedEdges() {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "depends on")
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        store.selectNode(source.id)
        store.deleteSelection()

        XCTAssertEqual(store.board.nodes.map(\.id), [target.id])
        XCTAssertTrue(store.board.edges.isEmpty)

        store.undo()

        XCTAssertEqual(store.board.nodes.map(\.id), [source.id, target.id])
        XCTAssertEqual(store.board.edges, [edge])
        XCTAssertEqual(store.selectedNodeIDs, [source.id])

        store.redo()

        XCTAssertEqual(store.board.nodes.map(\.id), [target.id])
        XCTAssertTrue(store.board.edges.isEmpty)
    }

    func testUndoRedoGroupingRestoresGroupState() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 140)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))

        store.selectNodes([first.id, second.id])
        store.groupSelectedNodes()

        XCTAssertEqual(store.board.groups.count, 1)
        XCTAssertNotNil(store.selectedGroupID)

        store.undo()

        XCTAssertTrue(store.board.groups.isEmpty)
        XCTAssertEqual(store.selectedNodeIDs, [first.id, second.id])
        XCTAssertNil(store.selectedGroupID)

        store.redo()

        XCTAssertEqual(store.board.groups.count, 1)
        XCTAssertEqual(store.selectedGroupID, store.board.groups[0].id)
    }

    func testNewEditClearsRedoHistory() {
        let store = BoardStore(board: Board(name: "Test", nodes: [], edges: []))

        store.addNode(from: ComponentTemplate.defaultTemplate)
        store.undo()

        XCTAssertTrue(store.canRedo)

        store.addNode(from: ComponentTemplate.defaultTemplate)

        XCTAssertFalse(store.canRedo)
        XCTAssertTrue(store.canUndo)
    }

    func testUndoTracksDirtyStateRelativeToLastSavedBoard() throws {
        let store = BoardStore(board: Board(name: "Test", nodes: [], edges: []))
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        store.addNode(from: ComponentTemplate.defaultTemplate)
        try store.save(to: url)
        let savedBoard = store.board

        XCTAssertFalse(store.isDirty)

        store.addNode(from: ComponentTemplate.defaultTemplate)
        XCTAssertTrue(store.isDirty)

        store.undo()
        XCTAssertEqual(store.board, savedBoard)
        XCTAssertFalse(store.isDirty)

        store.undo()
        XCTAssertNotEqual(store.board, savedBoard)
        XCTAssertTrue(store.isDirty)

        store.redo()
        XCTAssertEqual(store.board, savedBoard)
        XCTAssertFalse(store.isDirty)
    }

    func testSavingAndLoadingBoardFile() throws {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "sends to")
        let board = Board(name: "Saved Board", nodes: [source, target], edges: [edge])
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertFalse(store.isDirty)
        XCTAssertEqual(loadedStore.board, board)
        XCTAssertEqual(loadedStore.fileURL, url)
        XCTAssertFalse(loadedStore.isDirty)
    }

    func testSaveAsUpdatesBoardNameFromFilename() throws {
        let store = BoardStore(board: Board(name: "Untitled Board", nodes: [], edges: []))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Home Network")
            .appendingPathExtension("infracanvas")
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url, updatingBoardNameFromURL: true)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(store.board.name, "Home Network")
        XCTAssertEqual(loadedStore.board.name, "Home Network")
        XCTAssertEqual(store.documentTitle, "Home Network")
    }

    func testFailedSaveAsDoesNotChangeBoardNameOrDirtyState() {
        let node = testNode(title: "Original Node")
        let board = Board(name: "Original Name", nodes: [node], edges: [])
        let store = BoardStore(board: board)
        let missingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InfraCanvas-Missing-\(UUID().uuidString)", isDirectory: true)
        let url = missingDirectory.appendingPathComponent("Renamed Board.infracanvas")

        store.selectNode(node.id)
        store.updateSelectedNode(title: "Unsaved Node")
        XCTAssertTrue(store.isDirty)

        XCTAssertThrowsError(try store.save(to: url, updatingBoardNameFromURL: true))
        XCTAssertEqual(store.board.name, "Original Name")
        XCTAssertEqual(store.board.nodes.first?.title, "Unsaved Node")
        XCTAssertTrue(store.isDirty)
        XCTAssertNil(store.fileURL)
    }

    func testOpeningBoardFromDocumentURLLoadsFile() throws {
        let board = Board(name: "Finder Board", nodes: [testNode(title: "Opened")], edges: [])
        let savedStore = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try savedStore.save(to: url)

        let openedStore = BoardStore(board: .blank)
        openedStore.openBoard(from: url)

        XCTAssertEqual(openedStore.board, board)
        XCTAssertEqual(openedStore.fileURL, url)
        XCTAssertFalse(openedStore.isDirty)
    }

    func testSavingAndLoadingBoardBackgroundStyle() throws {
        let board = Board(name: "Solid Board", nodes: [], edges: [], backgroundStyle: .solid)
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(loadedStore.board.backgroundStyle, .solid)
        XCTAssertEqual(loadedStore.board, board)
    }

    func testSavingAndLoadingConnectorStyle() throws {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "routes", style: .orthogonal)
        let board = Board(name: "Saved Connector Style", nodes: [source, target], edges: [edge])
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(loadedStore.board.edges.first?.style, .orthogonal)
        XCTAssertEqual(loadedStore.board, board)
    }

    func testSavingAndLoadingConnectorKind() throws {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "routes", kind: .vpn)
        let board = Board(name: "Saved Connector Kind", nodes: [source, target], edges: [edge])
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(loadedStore.board.edges.first?.kind, .vpn)
        XCTAssertEqual(loadedStore.board, board)
    }

    func testSavingAndLoadingConnectorLabelVisibility() throws {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "routes", showsLabel: false)
        let board = Board(name: "Saved Connector Label Visibility", nodes: [source, target], edges: [edge])
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(loadedStore.board.edges.first?.showsLabel, false)
        XCTAssertEqual(loadedStore.board, board)
    }

    func testSavingAndLoadingManualConnectorRoute() throws {
        let source = testNode(title: "Source")
        let target = testNode(title: "Target", x: 220)
        let route = ManualConnectorRoute(
            sourceSide: .right,
            targetSide: .left,
            waypoints: [DiagramPoint(CGPoint(x: 160, y: 160))]
        )
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "routes", style: .orthogonal, manualRoute: route)
        let board = Board(name: "Saved Manual Route", nodes: [source, target], edges: [edge])
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(loadedStore.board.edges.first?.manualRoute, route)
        XCTAssertEqual(loadedStore.board, board)
    }

    func testSavingAndLoadingNodeNotes() throws {
        let node = DiagramNode(
            title: "Note",
            subtitle: "Context",
            notes: "A short paragraph that should survive saving and loading.",
            symbolName: "note.text",
            x: 10,
            y: 20,
            width: 180,
            height: 92,
            tint: .gray,
            category: .general
        )
        let board = Board(name: "Saved Notes", nodes: [node], edges: [])
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loadedStore = BoardStore(board: .blank)
        try loadedStore.load(from: url)

        XCTAssertEqual(loadedStore.board.nodes.first?.notes, node.notes)
        XCTAssertEqual(loadedStore.board, board)
    }

    func testLoadingOlderBoardWithoutGroupsDefaultsToEmptyGroups() throws {
        let json = """
        {
          "schemaVersion" : 1,
          "board" : {
            "id" : "\(UUID().uuidString)",
            "name" : "Old Board",
            "nodes" : [],
            "edges" : []
          }
        }
        """
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try json.data(using: .utf8)?.write(to: url)

        let store = BoardStore(board: .blank)
        try store.load(from: url)

        XCTAssertEqual(store.board.name, "Old Board")
        XCTAssertTrue(store.board.groups.isEmpty)
        XCTAssertEqual(store.board.backgroundStyle, .grid)
    }

    func testLoadingOlderConnectorWithoutStyleDefaultsToStraight() throws {
        let sourceID = UUID()
        let targetID = UUID()
        let edgeID = UUID()
        let json = """
        {
          "schemaVersion" : 4,
          "board" : {
            "id" : "\(UUID().uuidString)",
            "name" : "Old Connector Board",
            "nodes" : [
              {
                "id" : "\(sourceID.uuidString)",
                "title" : "Source",
                "subtitle" : "Older node",
                "notes" : "",
                "symbolName" : "square",
                "x" : 10,
                "y" : 20,
                "width" : 180,
                "height" : 92,
                "tint" : "blue",
                "category" : "Services"
              },
              {
                "id" : "\(targetID.uuidString)",
                "title" : "Target",
                "subtitle" : "Older node",
                "notes" : "",
                "symbolName" : "square",
                "x" : 240,
                "y" : 20,
                "width" : 180,
                "height" : 92,
                "tint" : "green",
                "category" : "Services"
              }
            ],
            "edges" : [
              {
                "id" : "\(edgeID.uuidString)",
                "sourceNodeID" : "\(sourceID.uuidString)",
                "targetNodeID" : "\(targetID.uuidString)",
                "label" : "older",
                "hasArrow" : true
              }
            ],
            "groups" : [],
            "backgroundStyle" : "grid"
          }
        }
        """
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try json.data(using: .utf8)?.write(to: url)

        let store = BoardStore(board: .blank)
        try store.load(from: url)

        XCTAssertEqual(store.board.edges.first?.style, .straight)
        XCTAssertEqual(store.board.edges.first?.showsLabel, true)
    }

    func testLoadingOlderNodeWithoutNotesDefaultsToEmptyString() throws {
        let nodeID = UUID()
        let json = """
        {
          "schemaVersion" : 2,
          "board" : {
            "id" : "\(UUID().uuidString)",
            "name" : "Old Notes Board",
            "nodes" : [
              {
                "id" : "\(nodeID.uuidString)",
                "title" : "Older Note",
                "subtitle" : "No notes field",
                "symbolName" : "note.text",
                "x" : 10,
                "y" : 20,
                "width" : 180,
                "height" : 92,
                "tint" : "gray",
                "category" : "General"
              }
            ],
            "edges" : [],
            "groups" : []
          }
        }
        """
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try json.data(using: .utf8)?.write(to: url)

        let store = BoardStore(board: .blank)
        try store.load(from: url)

        XCTAssertEqual(store.board.nodes.first?.id, nodeID)
        XCTAssertEqual(store.board.nodes.first?.notes, "")
    }

    func testLoadingFutureSchemaVersionIsRejectedWithoutChangingCurrentBoard() throws {
        let originalNode = testNode(title: "Current")
        let store = BoardStore(board: Board(name: "Current Board", nodes: [originalNode], edges: []))
        store.selectNode(originalNode.id)
        store.updateSelectedNode(title: "Unsaved Current")
        let originalBoard = store.board
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        let futureDocument = BoardDocument(
            schemaVersion: BoardDocument.currentSchemaVersion + 1,
            board: Board(name: "Future Board", nodes: [], edges: [])
        )
        try JSONEncoder().encode(futureDocument).write(to: url)

        XCTAssertThrowsError(try store.load(from: url)) { error in
            guard let documentError = error as? BoardDocumentError else {
                return XCTFail("Expected BoardDocumentError, received \(error)")
            }

            switch documentError {
            case .unsupportedSchemaVersion(let found, let supported):
                XCTAssertEqual(found, BoardDocument.currentSchemaVersion + 1)
                XCTAssertEqual(supported, BoardDocument.currentSchemaVersion)
            }
        }
        XCTAssertEqual(store.board, originalBoard)
        XCTAssertNil(store.fileURL)
        XCTAssertTrue(store.isDirty)
        XCTAssertTrue(store.canUndo)
        XCTAssertEqual(store.selectedNodeID, originalNode.id)
    }

    func testExportRendererFramesBoardContent() {
        let first = testNode(title: "First", x: -20, y: 10)
        let second = testNode(title: "Second", x: 180, y: 220)
        let renderer = BoardExportRenderer(board: Board(name: "Test", nodes: [first, second], edges: []))

        XCTAssertEqual(renderer.contentBounds.minX, -20)
        XCTAssertEqual(renderer.contentBounds.minY, 10)
        XCTAssertEqual(renderer.contentBounds.maxX, 280)
        XCTAssertEqual(renderer.contentBounds.maxY, 300)
    }

    func testExportPNGCreatesFile() throws {
        let store = BoardStore(board: Board(name: "Export", nodes: [testNode(title: "Node")], edges: []))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("InfraCanvas-\(UUID().uuidString)")
            .appendingPathExtension("png")
        defer { try? FileManager.default.removeItem(at: url) }

        try store.exportPNG(to: url)

        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 8)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    func testExportPDFCreatesFile() throws {
        let store = BoardStore(board: Board(name: "Export", nodes: [testNode(title: "Node")], edges: []))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("InfraCanvas-\(UUID().uuidString)")
            .appendingPathExtension("pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        try store.exportPDF(to: url)

        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 4)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .utf8), "%PDF")
    }

    func testSavingAddsInfraCanvasExtensionWhenMissing() throws {
        let store = BoardStore(board: Board(name: "Test", nodes: [], edges: []))
        let urlWithoutExtension = FileManager.default.temporaryDirectory
            .appendingPathComponent("InfraCanvas-\(UUID().uuidString)")
        let expectedURL = urlWithoutExtension.appendingPathExtension("infracanvas")
        defer { try? FileManager.default.removeItem(at: expectedURL) }

        try store.save(to: urlWithoutExtension)

        XCTAssertEqual(store.fileURL, expectedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedURL.path))
    }

    func testLoadingBoardClearsUndoRedoHistory() throws {
        let node = testNode(title: "Loaded")
        let savedBoard = Board(name: "Saved", nodes: [node], edges: [])
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try BoardStore(board: savedBoard).save(to: url)

        let store = BoardStore(board: Board(name: "Working", nodes: [], edges: []))
        store.addNode(from: ComponentTemplate.defaultTemplate)
        store.undo()

        XCTAssertTrue(store.canRedo)

        try store.load(from: url)

        XCTAssertEqual(store.board, savedBoard)
        XCTAssertFalse(store.canUndo)
        XCTAssertFalse(store.canRedo)
    }

    func testDistributingVariableWidthNodesEqualizesVisualGaps() {
        let first = testNode(title: "First", x: 0, y: 20, width: 100, height: 80)
        let second = testNode(title: "Second", x: 120, y: 20, width: 200, height: 80)
        let third = testNode(title: "Third", x: 400, y: 20, width: 100, height: 80)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: []))

        store.selectNodes([first.id, second.id, third.id])
        store.distributeSelectedNodes(.horizontal)

        let gapBeforeMiddle = store.board.nodes[1].x - (store.board.nodes[0].x + store.board.nodes[0].width)
        let gapAfterMiddle = store.board.nodes[2].x - (store.board.nodes[1].x + store.board.nodes[1].width)
        XCTAssertEqual(store.board.nodes[0].x, 0, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[1].x, 150, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[2].x, 400, accuracy: 0.001)
        XCTAssertEqual(gapBeforeMiddle, 50, accuracy: 0.001)
        XCTAssertEqual(gapAfterMiddle, 50, accuracy: 0.001)
    }

    func testDistributingVariableHeightNodesEqualizesVerticalGaps() {
        let first = testNode(title: "First", x: 20, y: 0, width: 100, height: 80)
        let second = testNode(title: "Second", x: 20, y: 90, width: 100, height: 140)
        let third = testNode(title: "Third", x: 20, y: 300, width: 100, height: 80)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second, third], edges: []))

        store.selectNodes([first.id, second.id, third.id])
        store.distributeSelectedNodes(.vertical)

        let gapBeforeMiddle = store.board.nodes[1].y - (store.board.nodes[0].y + store.board.nodes[0].height)
        let gapAfterMiddle = store.board.nodes[2].y - (store.board.nodes[1].y + store.board.nodes[1].height)
        XCTAssertEqual(store.board.nodes[1].y, 120, accuracy: 0.001)
        XCTAssertEqual(gapBeforeMiddle, 40, accuracy: 0.001)
        XCTAssertEqual(gapAfterMiddle, 40, accuracy: 0.001)
    }

    func testSelectAllNodesSelectsEveryNode() {
        let first = testNode(title: "First")
        let second = testNode(title: "Second", x: 200)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, second], edges: []))

        store.selectAllNodes()

        XCTAssertEqual(store.selectedNodeIDs, [first.id, second.id])
        XCTAssertEqual(store.activeTool, .select)
    }

    func testHandleEscapeCancelsPendingConnectionThenToolThenSelection() {
        let first = testNode(title: "First")
        let store = BoardStore(board: Board(name: "Test", nodes: [first], edges: []))

        store.startConnection(from: first.id)
        XCTAssertEqual(store.activeTool, .connect)
        XCTAssertEqual(store.connectionSourceNodeID, first.id)

        store.handleEscape()
        XCTAssertNil(store.connectionSourceNodeID)
        XCTAssertEqual(store.activeTool, .connect)

        store.handleEscape()
        XCTAssertEqual(store.activeTool, .select)
        XCTAssertEqual(store.selectedNodeIDs, [first.id])

        store.handleEscape()
        XCTAssertFalse(store.hasSelection)
    }

    func testZoomToFitFramesAllNodesAndCentersBoard() {
        let first = testNode(title: "First", x: 500, y: 400, width: 200, height: 100)
        let second = testNode(title: "Second", x: 1700, y: 1100, width: 200, height: 100)
        let store = BoardStore(board: Board(name: "Large", nodes: [first, second], edges: []))

        store.zoomToFit(viewportSize: CGSize(width: 800, height: 600), padding: 50)

        XCTAssertLessThan(store.zoom, 1.0)
        let boardCenterX: CGFloat = (500 + 1900) / 2
        let boardCenterY: CGFloat = (400 + 1200) / 2
        let screenCenterX = boardCenterX * store.zoom + store.viewportOffset.width
        let screenCenterY = boardCenterY * store.zoom + store.viewportOffset.height
        XCTAssertEqual(screenCenterX, 400, accuracy: 0.5)
        XCTAssertEqual(screenCenterY, 300, accuracy: 0.5)
    }

    func testZoomToSelectionFramesOnlySelectedNodes() {
        let first = testNode(title: "First", x: 100, y: 100, width: 200, height: 100)
        let far = testNode(title: "Far", x: 3000, y: 3000, width: 200, height: 100)
        let store = BoardStore(board: Board(name: "Test", nodes: [first, far], edges: []))

        store.selectNode(first.id)
        store.zoomToSelection(viewportSize: CGSize(width: 800, height: 600), padding: 80)

        let selectionCenterX = CGFloat(first.x + first.width / 2) * store.zoom + store.viewportOffset.width
        let selectionCenterY = CGFloat(first.y + first.height / 2) * store.zoom + store.viewportOffset.height
        XCTAssertEqual(selectionCenterX, 400, accuracy: 0.5)
        XCTAssertEqual(selectionCenterY, 300, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(store.zoom, 1.0)
    }

    func testRouteCacheReusesWorldRoutesAcrossNonGeometryChanges() {
        let source = testNode(title: "Source", x: 0, y: 0, width: 140, height: 80)
        let target = testNode(title: "Target", x: 320, y: 0, width: 140, height: 80)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "link", style: .orthogonal)
        let store = BoardStore(board: Board(name: "Test", nodes: [source, target], edges: [edge]))

        _ = store.routeCache.routes(for: store.board)
        XCTAssertEqual(store.routeCache.recomputationCount, 1)

        store.pan(by: CGSize(width: 120, height: -40))
        store.setZoom(1.5)
        store.selectNode(source.id)
        store.updateSelectedNode(title: "Renamed Source", tint: .purple)
        _ = store.routeCache.routes(for: store.board)
        XCTAssertEqual(store.routeCache.recomputationCount, 1)

        store.moveNodes([target.id], byWorldDelta: CGSize(width: 64, height: 32))
        _ = store.routeCache.routes(for: store.board)
        XCTAssertEqual(store.routeCache.recomputationCount, 2)
    }

    func testConnectorLabelWrapsLongLabelsInsteadOfTruncatingToSingleLine() {
        let shortSize = BoardRenderer.connectorLabelSize(for: "fills")
        let longSize = BoardRenderer.connectorLabelSize(for: "adjusts coagulant feed rate based on raw turbidity reading")

        XCTAssertGreaterThan(longSize.height, shortSize.height)
        XCTAssertLessThanOrEqual(longSize.width, BoardRenderer.labelMaxTextWidth + BoardRenderer.labelHorizontalPadding * 2 + 1)
    }

    func testExportRendererContentBoundsIncludesRoutedPerimeterConnectors() {
        let source = testNode(title: "Source", x: 0, y: 0, width: 100, height: 80)
        let blocker = testNode(title: "Blocker", x: 150, y: -40, width: 100, height: 160)
        let target = testNode(title: "Target", x: 300, y: 0, width: 100, height: 80)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "detours around", style: .orthogonal)
        let board = Board(name: "Detour", nodes: [source, blocker, target], edges: [edge])

        let renderer = BoardExportRenderer(board: board)
        let route = renderer.routes[edge.id]
        XCTAssertNotNil(route)

        for point in route?.points ?? [] {
            XCTAssertTrue(
                renderer.contentBounds.contains(point),
                "Expected contentBounds \(renderer.contentBounds) to contain routed point \(point)"
            )
        }
    }

    func testExportSVGCreatesValidVectorMarkup() throws {
        let source = testNode(title: "API Gateway", x: 0, y: 0, width: 180, height: 92)
        let target = testNode(title: "Postgres & Cache", x: 280, y: 0, width: 180, height: 92)
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "reads <fast>", style: .orthogonal)
        let store = BoardStore(board: Board(name: "Service Map", nodes: [source, target], edges: [edge]))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("InfraCanvas-\(UUID().uuidString)")
            .appendingPathExtension("svg")
        defer { try? FileManager.default.removeItem(at: url) }

        try store.exportSVG(to: url, options: BoardExportOptions(appearance: .light, backgroundMode: .transparent))

        let svg = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(svg.contains("<svg"))
        XCTAssertTrue(svg.contains("</svg>"))
        XCTAssertTrue(svg.contains("API Gateway"))
        XCTAssertTrue(svg.contains("Postgres &amp; Cache"))
        XCTAssertTrue(svg.contains("reads &lt;fast&gt;"))
        XCTAssertFalse(svg.contains("<rect x=\"0\" y=\"0\""))
    }

    func testTransparentPNGExportLeavesCornerTransparent() throws {
        let board = Board(name: "Alpha", nodes: [testNode(title: "Node", x: 0, y: 0)], edges: [])
        let renderer = BoardExportRenderer(
            board: board,
            options: BoardExportOptions(appearance: .light, backgroundMode: .transparent, scale: 1)
        )
        let pngData = try renderer.pngData()
        let rep = try XCTUnwrap(NSBitmapImageRep(data: pngData))
        let cornerColor = try XCTUnwrap(rep.colorAt(x: 2, y: 2))

        XCTAssertEqual(cornerColor.alphaComponent, 0, accuracy: 0.01)
    }

    func testCopyAsPNGAndSVGPopulatePasteboard() {
        let first = testNode(title: "First", x: 0, y: 0)
        let second = testNode(title: "Second", x: 240, y: 0)
        let store = BoardStore(board: Board(name: "Clipboard", nodes: [first, second], edges: []))

        let pngPasteboard = NSPasteboard.withUniqueName()
        store.selectNode(first.id)
        store.copyAsPNG(selectionOnly: true, to: pngPasteboard)
        let pngData = pngPasteboard.data(forType: .png)
        XCTAssertNotNil(pngData)
        XCTAssertEqual(Array((pngData ?? Data()).prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let svgPasteboard = NSPasteboard.withUniqueName()
        store.copyAsSVG(selectionOnly: true, to: svgPasteboard)
        let svgText = svgPasteboard.string(forType: .string)
        XCTAssertNotNil(svgText)
        XCTAssertTrue(svgText?.contains("First") == true)
        XCTAssertFalse(svgText?.contains("Second") == true)
    }

    func testComponentTemplateDragPayloadRoundTrips() {
        let router = ComponentTemplate.library.first { $0.title == "Router" && $0.category == .network }
        XCTAssertNotNil(router)

        let encoded = router?.dragString ?? ""
        XCTAssertTrue(encoded.hasPrefix(ComponentTemplate.dragPayloadPrefix))

        let decoded = ComponentTemplate.fromDragString(encoded)
        XCTAssertEqual(decoded?.title, "Router")
        XCTAssertEqual(decoded?.category, .network)
        XCTAssertNil(ComponentTemplate.fromDragString("plain text"))
    }

    func testAddingRepeatedTemplatesStaggersPositionsInsteadOfStacking() {
        let store = BoardStore(board: Board(name: "Stagger", nodes: [], edges: []))

        store.addNode(from: ComponentTemplate.defaultTemplate)
        store.addNode(from: ComponentTemplate.defaultTemplate)

        XCTAssertEqual(store.board.nodes.count, 2)
        XCTAssertNotEqual(store.board.nodes[0].position, store.board.nodes[1].position)
    }

    func testResizingFromLeftAndBottomHandlesAnchorsOppositeEdges() {
        let node = testNode(title: "Box", x: 100, y: 100, width: 200, height: 120)
        let originalRect = CGRect(x: 100, y: 100, width: 200, height: 120)
        let store = BoardStore(board: Board(name: "Resize", nodes: [node], edges: []))

        store.resizeNode(
            node.id,
            from: originalRect,
            handle: .left,
            byScreenDelta: CGSize(width: -40, height: 0),
            snapToGrid: false
        )
        XCTAssertEqual(store.board.nodes[0].x, 60, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].width, 240, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].x + store.board.nodes[0].width, 300, accuracy: 0.001)

        // Clamping to minimum width keeps right edge anchored at 300.
        store.resizeNode(
            node.id,
            from: originalRect,
            handle: .left,
            byScreenDelta: CGSize(width: 500, height: 0),
            snapToGrid: false
        )
        XCTAssertEqual(store.board.nodes[0].width, store.minimumNodeWidth, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].x + store.board.nodes[0].width, 300, accuracy: 0.001)

        // Bottom handle keeps top edge anchored at 220.
        store.resizeNode(
            node.id,
            from: originalRect,
            handle: .bottom,
            byScreenDelta: CGSize(width: 0, height: -30),
            snapToGrid: false
        )
        XCTAssertEqual(store.board.nodes[0].y, 70, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].height, 150, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].y + store.board.nodes[0].height, 220, accuracy: 0.001)
    }

    func testResizingTopLeftCornerPreservesAspectRatioWithBottomRightAnchored() {
        let node = testNode(title: "Box", x: 100, y: 100, width: 200, height: 100)
        let originalRect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let store = BoardStore(board: Board(name: "Aspect", nodes: [node], edges: []))

        store.resizeNode(
            node.id,
            from: originalRect,
            handle: .topLeft,
            byScreenDelta: CGSize(width: -100, height: 10),
            preserveAspectRatio: true,
            snapToGrid: false
        )

        XCTAssertEqual(store.board.nodes[0].width, 300, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].height, 150, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].x + store.board.nodes[0].width, 300, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[0].y, 100, accuracy: 0.001)
    }

    func testSmartAlignmentSnapsMovingNodeToNeighborEdgesAndCenters() {
        let anchor = CGRect(x: 200, y: 100, width: 180, height: 92)
        let moving = CGRect(x: 204, y: 260, width: 180, height: 92)

        let result = SmartAlignmentEngine.align(movingBounds: moving, against: [anchor], threshold: 6)

        XCTAssertEqual(result.snappedDelta.width, -4, accuracy: 0.001)
        XCTAssertEqual(result.snappedDelta.height, 0, accuracy: 0.001)
        XCTAssertEqual(result.guides.count, 1)
        XCTAssertEqual(result.guides.first?.axis, .vertical)
        XCTAssertEqual(result.guides.first?.coordinate ?? 0, 200, accuracy: 0.001)
    }

    func testMoveNodesWithSmartAlignSnapsAlignedAxisAndReturnsGuides() {
        let anchor = testNode(title: "Anchor", x: 100, y: 100, width: 180, height: 92)
        let moving = testNode(title: "Moving", x: 100, y: 300, width: 180, height: 92)
        let store = BoardStore(board: Board(name: "Guides", nodes: [anchor, moving], edges: []))
        let originals = store.positions(for: [moving.id])

        let guides = store.moveNodes(
            [moving.id],
            from: originals,
            byScreenDelta: CGSize(width: 4, height: -15),
            snapToGrid: false,
            smartAlign: true,
            alignmentThreshold: 6,
            registerUndo: false
        )

        XCTAssertEqual(store.board.nodes[1].x, 100, accuracy: 0.001)
        XCTAssertEqual(store.board.nodes[1].y, 285, accuracy: 0.001)
        XCTAssertTrue(guides.contains { $0.axis == .vertical && abs($0.coordinate - 100) < 0.01 })
    }

    func testPanViewportToCenterPositionsRequestedWorldPointAtViewportCenter() {
        let store = BoardStore(board: Board(name: "Minimap", nodes: [], edges: []))
        store.zoom = 1.5

        store.panViewportToCenter(worldPoint: CGPoint(x: 400, y: 200), viewportSize: CGSize(width: 1000, height: 600))

        let screenX = 400 * store.zoom + store.viewportOffset.width
        let screenY = 200 * store.zoom + store.viewportOffset.height
        XCTAssertEqual(screenX, 500, accuracy: 0.001)
        XCTAssertEqual(screenY, 300, accuracy: 0.001)
    }

    func testSavingAndLoadingNodeShapesStylesArrowsAndGroupFrames() throws {
        var source = testNode(title: "Decision", x: 0, y: 0, width: 196, height: 112)
        source.shape = .diamond
        source.fillStyle = .tinted
        source.borderStyle = .dashed
        source.hasShadow = true

        var target = testNode(title: "Primary DB", x: 300, y: 0, width: 180, height: 96)
        target.shape = .cylinder
        target.fillStyle = .solid

        let edge = DiagramEdge(
            sourceNodeID: source.id,
            targetNodeID: target.id,
            label: "syncs",
            startArrow: .circle,
            endArrow: .diamond,
            style: .curved,
            kind: .fiber
        )
        let group = DiagramGroup(name: "Data Tier", nodeIDs: [source.id, target.id], tint: .orange, showsFrame: true)
        let board = Board(
            name: "Visual Styles",
            nodes: [source, target],
            edges: [edge],
            groups: [group],
            lineJumpsEnabled: false
        )
        let store = BoardStore(board: board)
        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }

        try store.save(to: url)

        let loaded = BoardStore(board: .blank)
        try loaded.load(from: url)

        XCTAssertEqual(loaded.board, board)
        XCTAssertEqual(loaded.board.nodes[0].shape, .diamond)
        XCTAssertEqual(loaded.board.nodes[0].fillStyle, .tinted)
        XCTAssertEqual(loaded.board.nodes[0].borderStyle, .dashed)
        XCTAssertTrue(loaded.board.nodes[0].hasShadow)
        XCTAssertEqual(loaded.board.nodes[1].shape, .cylinder)
        XCTAssertEqual(loaded.board.edges[0].style, .curved)
        XCTAssertEqual(loaded.board.edges[0].startArrow, .circle)
        XCTAssertEqual(loaded.board.edges[0].endArrow, .diamond)
        XCTAssertEqual(loaded.board.groups[0].tint, .orange)
        XCTAssertFalse(loaded.board.lineJumpsEnabled)
    }

    func testReverseEdgeSwapsEndpointsAndManualWaypointsWithUndo() {
        let source = testNode(title: "Source", x: 0, y: 0)
        let target = testNode(title: "Target", x: 300, y: 0)
        let route = ManualConnectorRoute(
            sourceSide: .right,
            targetSide: .left,
            waypoints: [DiagramPoint(CGPoint(x: 120, y: 120)), DiagramPoint(CGPoint(x: 220, y: 120))]
        )
        let edge = DiagramEdge(sourceNodeID: source.id, targetNodeID: target.id, label: "flow", style: .orthogonal, manualRoute: route)
        let store = BoardStore(board: Board(name: "Reverse", nodes: [source, target], edges: [edge]))

        store.reverseEdge(edge.id)

        XCTAssertEqual(store.board.edges[0].sourceNodeID, target.id)
        XCTAssertEqual(store.board.edges[0].targetNodeID, source.id)
        XCTAssertEqual(store.board.edges[0].manualRoute?.sourceSide, .left)
        XCTAssertEqual(store.board.edges[0].manualRoute?.targetSide, .right)
        XCTAssertEqual(store.board.edges[0].manualRoute?.waypoints.first?.point, CGPoint(x: 220, y: 120))

        store.undo()
        XCTAssertEqual(store.board.edges[0].sourceNodeID, source.id)
        XCTAssertEqual(store.board.edges[0].targetNodeID, target.id)
    }

    func testBulkStyleUpdateAndMatchSizeApplyAcrossSelection() {
        let first = testNode(title: "First", x: 0, y: 0, width: 220, height: 110)
        let second = testNode(title: "Second", x: 300, y: 0, width: 160, height: 80)
        let store = BoardStore(board: Board(name: "Bulk", nodes: [first, second], edges: []))

        store.selectNodes([first.id, second.id])
        store.updateSelectedNodes(tint: .green, shape: .pill, fillStyle: .tinted, borderStyle: .dashed)
        store.matchSelectedNodesSize(.horizontal)
        store.matchSelectedNodesSize(.vertical)

        for node in store.board.nodes {
            XCTAssertEqual(node.tint, .green)
            XCTAssertEqual(node.shape, .pill)
            XCTAssertEqual(node.fillStyle, .tinted)
            XCTAssertEqual(node.borderStyle, .dashed)
            XCTAssertEqual(node.width, 220)
            XCTAssertEqual(node.height, 110)
        }
    }

    func testBackgroundContainerNodesAreExcludedFromConnectorObstacleAvoidance() {
        var zone = testNode(title: "VPC", x: -40, y: -40, width: 520, height: 200)
        zone.shape = .container
        let left = testNode(title: "Left", x: 0, y: 20, width: 100, height: 80)
        let right = testNode(title: "Right", x: 300, y: 20, width: 100, height: 80)
        let edge = DiagramEdge(sourceNodeID: left.id, targetNodeID: right.id, label: "internal", style: .orthogonal)
        let board = Board(name: "Container", nodes: [zone, left, right], edges: [edge])

        let routes = BoardRouteCache.computeRoutes(for: board)
        let route = routes[edge.id]
        XCTAssertNotNil(route)
        // Direct horizontal route inside the VPC instead of detouring around the VPC bounds.
        XCTAssertEqual(route?.bendCount, 0)
        XCTAssertEqual(route?.start.y ?? 0, 60, accuracy: 0.5)
        XCTAssertEqual(route?.end.y ?? 0, 60, accuracy: 0.5)
    }

    func testSVGRendersDiamondCylinderCurvedConnectorAndGroupFrame() {
        var decision = testNode(title: "Valid?", x: 0, y: 0, width: 180, height: 100)
        decision.shape = .diamond
        var db = testNode(title: "Orders DB", x: 320, y: 0, width: 180, height: 96)
        db.shape = .cylinder
        let edge = DiagramEdge(
            sourceNodeID: decision.id,
            targetNodeID: db.id,
            label: "writes",
            startArrow: .circle,
            endArrow: .open,
            style: .curved
        )
        let group = DiagramGroup(name: "Core Flow", nodeIDs: [decision.id, db.id], tint: .purple, showsFrame: true)
        let board = Board(name: "Rich SVG", nodes: [decision, db], edges: [edge], groups: [group])

        let svg = BoardExportRenderer(board: board).svgString()

        XCTAssertTrue(svg.contains("<polygon points="))
        XCTAssertTrue(svg.contains("<ellipse "))
        XCTAssertTrue(svg.contains(" C "))
        XCTAssertTrue(svg.contains("<circle "))
        XCTAssertTrue(svg.contains("Core Flow"))
    }

    func testMultiPageWorkflowPersistsAndSupportsUndo() throws {
        let store = BoardStore(board: Board(name: "MultiPage", nodes: [testNode(title: "Overview Node")], edges: []))
        XCTAssertEqual(store.pages.count, 1)
        XCTAssertEqual(store.activePageIndex, 0)

        store.addPage(named: "Network")
        XCTAssertEqual(store.pages.count, 2)
        XCTAssertEqual(store.activePageIndex, 1)
        XCTAssertTrue(store.board.nodes.isEmpty)

        store.addNode(from: ComponentTemplate.defaultTemplate)
        XCTAssertEqual(store.board.nodes.count, 1)

        store.renamePage(at: 1, to: "Network Topology")
        XCTAssertEqual(store.pages[1].name, "Network Topology")

        let url = temporaryBoardURL()
        defer { try? FileManager.default.removeItem(at: url) }
        try store.save(to: url)

        let reloaded = BoardStore(board: .blank)
        try reloaded.load(from: url)
        XCTAssertEqual(reloaded.pages.count, 2)
        XCTAssertEqual(reloaded.activePageIndex, 1)
        XCTAssertEqual(reloaded.pages[1].name, "Network Topology")
        XCTAssertEqual(reloaded.board.nodes.count, 1)

        reloaded.selectPage(at: 0)
        XCTAssertEqual(reloaded.board.nodes.first?.title, "Overview Node")

        reloaded.deletePage(at: 1)
        XCTAssertEqual(reloaded.pages.count, 1)
        reloaded.undo()
        XCTAssertEqual(reloaded.pages.count, 2)
    }

    func testLockedNodesIgnoreMoveResizeAlignAndDelete() {
        let locked = testNode(title: "Locked", x: 100, y: 100, width: 180, height: 92)
        let unlocked = testNode(title: "Free", x: 320, y: 100, width: 180, height: 92)
        let store = BoardStore(board: Board(name: "Lock", nodes: [locked, unlocked], edges: []))

        store.setLocked(true, for: [locked.id])
        store.selectNodes([locked.id, unlocked.id])
        store.moveNodes([locked.id, unlocked.id], byWorldDelta: CGSize(width: 50, height: 50))
        store.resizeNode(locked.id, from: CGRect(x: 100, y: 100, width: 180, height: 92), handle: .right, byScreenDelta: CGSize(width: 40, height: 0), snapToGrid: false)
        store.deleteSelection()

        XCTAssertEqual(store.board.nodes.count, 1)
        XCTAssertEqual(store.board.nodes[0].id, locked.id)
        XCTAssertEqual(store.board.nodes[0].x, 100)
        XCTAssertEqual(store.board.nodes[0].y, 100)
        XCTAssertEqual(store.board.nodes[0].width, 180)
    }

    func testHiddenNodesAreOmittedFromRoutesAndRestoredByShowAll() {
        let first = testNode(title: "First", x: 0, y: 0)
        let second = testNode(title: "Second", x: 260, y: 0)
        let edge = DiagramEdge(sourceNodeID: first.id, targetNodeID: second.id, label: "link")
        let store = BoardStore(board: Board(name: "Hide", nodes: [first, second], edges: [edge]))

        store.setHidden(true, for: [second.id])
        XCTAssertTrue(BoardRouteCache.computeRoutes(for: store.board).isEmpty)

        store.showAllHiddenNodes()
        XCTAssertFalse(store.board.nodes[1].isHidden)
        XCTAssertEqual(BoardRouteCache.computeRoutes(for: store.board).count, 1)
    }

    func testShapeDataMetadataAndFindOnCanvasMatchFields() {
        let node = testNode(title: "API", x: 20, y: 20)
        let store = BoardStore(board: Board(name: "Data", nodes: [node], edges: []))

        store.addMetadataField(to: node.id, key: "CIDR", value: "10.24.0.0/16")
        XCTAssertEqual(store.board.nodes[0].metadata.count, 1)
        XCTAssertEqual(store.matchingNodeIDs(for: "10.24.0"), [node.id])

        let fieldID = store.board.nodes[0].metadata[0].id
        store.updateMetadataField(nodeID: node.id, fieldID: fieldID, value: "10.99.0.0/16")
        XCTAssertEqual(store.matchingNodeIDs(for: "10.99"), [node.id])

        store.removeMetadataField(nodeID: node.id, fieldID: fieldID)
        XCTAssertTrue(store.board.nodes[0].metadata.isEmpty)
    }

    func testAutoLayoutArrangesNodesIntoDistinctLayers() {
        let a = testNode(title: "A", x: 0, y: 0, width: 180, height: 92)
        let b = testNode(title: "B", x: 0, y: 0, width: 180, height: 92)
        let c = testNode(title: "C", x: 0, y: 0, width: 180, height: 92)
        let edges = [
            DiagramEdge(sourceNodeID: a.id, targetNodeID: b.id, label: ""),
            DiagramEdge(sourceNodeID: b.id, targetNodeID: c.id, label: "")
        ]
        let store = BoardStore(board: Board(name: "Layout", nodes: [a, b, c], edges: edges))

        store.autoLayout(direction: .leftToRight)
        XCTAssertLessThan(store.board.nodes[0].x, store.board.nodes[1].x)
        XCTAssertLessThan(store.board.nodes[1].x, store.board.nodes[2].x)

        store.autoLayout(direction: .topToBottom)
        XCTAssertGreaterThan(store.board.nodes[0].y, store.board.nodes[1].y)
        XCTAssertGreaterThan(store.board.nodes[1].y, store.board.nodes[2].y)
    }

    func testMermaidExportAndImportRoundTripShapesSubgraphsAndEdges() {
        let mermaid = """
        flowchart LR
            client([Browser]) -->|HTTPS| api(API Gateway)
            subgraph data["Data Layer"]
                api --> db[(Orders DB)]
                api -.-> cache(Redis Cache)
            end
            check{Valid?} <--> api
        """

        let imported = MermaidCodec.importMermaid(mermaid, boardName: "Mermaid Test")
        XCTAssertEqual(imported.nodes.count, 5)
        XCTAssertEqual(imported.edges.count, 4)
        XCTAssertEqual(imported.groups.count, 1)
        XCTAssertEqual(imported.groups[0].name, "Data Layer")
        XCTAssertEqual(imported.nodes.first { $0.title == "Orders DB" }?.shape, .cylinder)
        XCTAssertEqual(imported.nodes.first { $0.title == "Valid?" }?.shape, .diamond)
        XCTAssertEqual(imported.nodes.first { $0.title == "Browser" }?.shape, .pill)

        let exported = MermaidCodec.exportMermaid(board: imported)
        XCTAssertTrue(exported.contains("flowchart LR"))
        XCTAssertTrue(exported.contains("subgraph"))
        XCTAssertTrue(exported.contains("[(\"Orders DB\")]"))
        XCTAssertTrue(exported.contains("{\"Valid?\"}"))
        XCTAssertTrue(exported.contains("<-->"))
        XCTAssertTrue(exported.contains("-.->"))
    }

    func testStarterBoardTemplatesBuildValidPages() {
        XCTAssertGreaterThanOrEqual(BoardTemplates.all.count, 5)
        for template in BoardTemplates.all {
            let pages = template.makePages()
            XCTAssertFalse(pages.isEmpty, "Template \(template.title) should create at least one page")
            if template.id != "blank" {
                XCTAssertFalse(pages[0].nodes.isEmpty, "Template \(template.title) should include starter nodes")
            }
        }
    }

    func testAIWorkflowGuideStarterPromptMatchesCurrentSchemaAndEnums() {
        let prompt = AIWorkflowGuide.starterPrompt
        XCTAssertTrue(prompt.contains("\"schemaVersion\": \(BoardDocument.currentSchemaVersion)"))

        for shape in NodeShape.allCases {
            XCTAssertTrue(prompt.contains(shape.rawValue), "Missing shape \(shape.rawValue) in AI starter prompt")
        }
        for kind in ConnectorKind.allCases {
            XCTAssertTrue(prompt.contains(kind.rawValue), "Missing connector kind \(kind.rawValue) in AI starter prompt")
        }
        for category in ComponentCategory.allCases {
            XCTAssertTrue(prompt.contains(category.rawValue), "Missing category \(category.rawValue) in AI starter prompt")
        }
        XCTAssertFalse(AIWorkflowGuide.examplePrompts.isEmpty)
        XCTAssertFalse(AIWorkflowGuide.mermaidStarterPrompt.isEmpty)
    }

    private func testNode(
        title: String,
        x: Double = 10,
        y: Double = 20,
        width: Double = 100,
        height: Double = 80,
        notes: String = ""
    ) -> DiagramNode {
        DiagramNode(
            title: title,
            subtitle: "Subtitle",
            notes: notes,
            symbolName: "square",
            x: x,
            y: y,
            width: width,
            height: height,
            tint: .blue,
            category: .service
        )
    }

    private func temporaryBoardURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("InfraCanvas-\(UUID().uuidString)")
            .appendingPathExtension("infracanvas")
    }
}
