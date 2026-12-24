import AppKit
import SwiftUI

@main
struct InfraCanvasApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var appDelegate

    init() {
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "missing bundle identifier"
        NSLog("InfraCanvas launched with bundle identifier: %@", bundleIdentifier)
    }

    var body: some Scene {
        WindowGroup {
            BoardWindowView(appDelegate: appDelegate)
        }
        .windowStyle(.titleBar)
        .commands {
            BoardCommands()
        }
    }
}

private struct BoardWindowView: View {
    let appDelegate: AppLifecycleDelegate
    @StateObject private var boardStore = BoardStore()

    var body: some View {
        ContentView()
            .environmentObject(boardStore)
            .focusedSceneObject(boardStore)
            .frame(minWidth: 1080, minHeight: 720)
            .onAppear {
                appDelegate.register(boardStore)
            }
            .onDisappear {
                appDelegate.unregister(boardStore)
            }
            .onOpenURL { url in
                boardStore.openBoard(from: url)
            }
    }
}

private struct BoardCommands: Commands {
    @FocusedObject private var boardStore: BoardStore?

    var body: some Commands {
        if let boardStore {
            CommandGroup(replacing: .newItem) {
                Button("New Board") {
                    boardStore.newBoard()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New from Template...") {
                    boardStore.isShowingTemplateGallery = true
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                Button("New Page") {
                    boardStore.addPage()
                }
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if let textView = activeNonInspectorTextView(for: boardStore),
                       textView.undoManager?.canUndo == true {
                        textView.undoManager?.undo()
                    } else {
                        boardStore.undo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command])
                .disabled(!boardStore.canUndo && !boardStore.isTextInputFocused)

                Button("Redo") {
                    if let textView = activeNonInspectorTextView(for: boardStore),
                       textView.undoManager?.canRedo == true {
                        textView.undoManager?.redo()
                    } else {
                        boardStore.redo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!boardStore.canRedo && !boardStore.isTextInputFocused)
            }

            CommandGroup(after: .newItem) {
                Button("Open...") {
                    boardStore.openBoard()
                }
                .keyboardShortcut("o", modifiers: [.command])
            }

            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    boardStore.save()
                }
                .keyboardShortcut("s", modifiers: [.command])

                Button("Save As...") {
                    boardStore.saveAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandGroup(after: .saveItem) {
                Button("Export as PNG...") {
                    boardStore.exportPNG()
                }
                .keyboardShortcut("e", modifiers: [.command])

                Button("Export as PDF...") {
                    boardStore.exportPDF()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Button("Export as SVG...") {
                    boardStore.exportSVG()
                }
                .keyboardShortcut("e", modifiers: [.command, .option])

                Button("Export as Mermaid...") {
                    boardStore.exportMermaid()
                }

                Divider()

                Button("Import from Mermaid...") {
                    boardStore.isShowingMermaidImport = true
                }
            }

            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    if ActiveTextResponder.isEditingText {
                        NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                    } else {
                        boardStore.cutSelection()
                    }
                }
                .keyboardShortcut("x", modifiers: [.command])
                .disabled(!boardStore.isTextInputFocused && !boardStore.canCopySelection)

                Button("Copy") {
                    if ActiveTextResponder.isEditingText {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    } else {
                        boardStore.copySelection()
                    }
                }
                .keyboardShortcut("c", modifiers: [.command])
                .disabled(!boardStore.isTextInputFocused && !boardStore.canCopySelection)

                Button("Copy as PNG") {
                    boardStore.copyAsPNG(selectionOnly: !boardStore.selectedNodeIDs.isEmpty)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(boardStore.board.nodes.isEmpty)

                Button("Copy as SVG") {
                    boardStore.copyAsSVG(selectionOnly: !boardStore.selectedNodeIDs.isEmpty)
                }
                .disabled(boardStore.board.nodes.isEmpty)

                Button("Copy as Mermaid") {
                    boardStore.copyAsMermaid()
                }
                .disabled(boardStore.board.nodes.isEmpty)

                Button("Paste") {
                    if ActiveTextResponder.isEditingText {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    } else {
                        boardStore.pasteSelection()
                    }
                }
                .keyboardShortcut("v", modifiers: [.command])
                .disabled(!boardStore.isTextInputFocused && !boardStore.canPasteSelection)

                Button("Duplicate") {
                    boardStore.duplicateSelection()
                }
                .keyboardShortcut("d", modifiers: [.command])
                .disabled(!boardStore.canCopySelection)

                Divider()

                Button("Select All") {
                    if ActiveTextResponder.isEditingText {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else {
                        boardStore.selectAllNodes()
                    }
                }
                .keyboardShortcut("a", modifiers: [.command])
                .disabled(!boardStore.isTextInputFocused && !boardStore.canSelectAllNodes)

                Button("Find on Canvas...") {
                    boardStore.isFindBarPresented.toggle()
                }
                .keyboardShortcut("f", modifiers: [.command])
            }

            CommandMenu("Canvas") {
                Button("Add Component") {
                    boardStore.addNode(from: ComponentTemplate.defaultTemplate)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Connect Selected Components") {
                    boardStore.connectSelectedNodes()
                }
                .keyboardShortcut("l", modifiers: [.command])
                .disabled(!boardStore.canConnectSelectedNodes)

                Menu("Default Connector Type") {
                    Picker("Default Connector Type", selection: Binding(
                        get: { boardStore.activeConnectorKind },
                        set: { boardStore.activeConnectorKind = $0 }
                    )) {
                        ForEach(ConnectorKind.allCases) { kind in
                            Label(kind.title, systemImage: kind.symbolName)
                                .tag(kind)
                        }
                    }
                }

                Button("Zoom In") {
                    boardStore.zoomIn()
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button("Zoom Out") {
                    boardStore.zoomOut()
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("Reset View") {
                    boardStore.resetViewport()
                }
                .keyboardShortcut("0", modifiers: [.command])

                Button("Zoom to Fit") {
                    boardStore.zoomToFit()
                }
                .keyboardShortcut("1", modifiers: [.command])
                .disabled(boardStore.board.nodes.isEmpty)

                Button("Zoom to Selection") {
                    boardStore.zoomToSelection()
                }
                .keyboardShortcut("2", modifiers: [.command])
                .disabled(!boardStore.canZoomToSelection)

                Button(boardStore.snapToGrid ? "Disable Snap to Grid" : "Enable Snap to Grid") {
                    boardStore.snapToGrid.toggle()
                }
                .keyboardShortcut("'", modifiers: [.command])

                Button(boardStore.board.backgroundStyle == .grid ? "Use Solid Background" : "Use Grid Background") {
                    boardStore.toggleBackgroundStyle()
                }

                Button("Show All Hidden Components") {
                    boardStore.showAllHiddenNodes()
                }
                .disabled(!boardStore.board.nodes.contains(where: \.isHidden))
            }

            CommandMenu("Arrange") {
                Button("Align Left") {
                    boardStore.alignSelectedNodes(.left)
                }
                .disabled(!boardStore.canAlignSelectedNodes)

                Button("Align Center") {
                    boardStore.alignSelectedNodes(.horizontalCenter)
                }
                .disabled(!boardStore.canAlignSelectedNodes)

                Button("Align Right") {
                    boardStore.alignSelectedNodes(.right)
                }
                .disabled(!boardStore.canAlignSelectedNodes)

                Divider()

                Button("Align Top") {
                    boardStore.alignSelectedNodes(.top)
                }
                .disabled(!boardStore.canAlignSelectedNodes)

                Button("Align Middle") {
                    boardStore.alignSelectedNodes(.verticalMiddle)
                }
                .disabled(!boardStore.canAlignSelectedNodes)

                Button("Align Bottom") {
                    boardStore.alignSelectedNodes(.bottom)
                }
                .disabled(!boardStore.canAlignSelectedNodes)

                Divider()

                Button("Distribute Horizontally") {
                    boardStore.distributeSelectedNodes(.horizontal)
                }
                .disabled(!boardStore.canDistributeSelectedNodes)

                Button("Distribute Vertically") {
                    boardStore.distributeSelectedNodes(.vertical)
                }
                .disabled(!boardStore.canDistributeSelectedNodes)

                Divider()

                Button("Auto-Layout (Left to Right)") {
                    boardStore.autoLayout(direction: .leftToRight)
                }
                .disabled(boardStore.board.nodes.isEmpty)

                Button("Auto-Layout (Top to Bottom)") {
                    boardStore.autoLayout(direction: .topToBottom)
                }
                .disabled(boardStore.board.nodes.isEmpty)

                Divider()

                Button("Group Selection") {
                    boardStore.groupSelectedNodes()
                }
                .keyboardShortcut("g", modifiers: [.command])
                .disabled(!boardStore.canGroupSelectedNodes)

                Button("Ungroup") {
                    boardStore.ungroupSelection()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!boardStore.canUngroupSelection)

                Divider()

                Button("Bring Forward") {
                    boardStore.bringSelectionForward()
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!boardStore.canReorderSelection)

                Button("Send Backward") {
                    boardStore.sendSelectionBackward()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!boardStore.canReorderSelection)

                Button("Bring to Front") {
                    boardStore.bringSelectionToFront()
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(!boardStore.canReorderSelection)

                Button("Send to Back") {
                    boardStore.sendSelectionToBack()
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(!boardStore.canReorderSelection)
            }

            CommandGroup(replacing: .help) {
                Button("Using AI with InfraCanvas…") {
                    boardStore.isShowingAIHelp = true
                }

                Button("Copy AI Starter Prompt") {
                    AIWorkflowGuide.copyToPasteboard(AIWorkflowGuide.starterPrompt)
                }

                Divider()

                Button("InfraCanvas Wiki on GitHub") {
                    NSWorkspace.shared.open(AIWorkflowGuide.wikiURL)
                }

                Button("AI Guide on GitHub Wiki") {
                    NSWorkspace.shared.open(AIWorkflowGuide.aiWikiPageURL)
                }
            }
        }
    }

    @MainActor
    private func activeNonInspectorTextView(for boardStore: BoardStore) -> NSTextView? {
        guard !boardStore.isInspectorTextEditingActive else { return nil }
        return ActiveTextResponder.activeTextView
    }
}

@MainActor
private enum ActiveTextResponder {
    static var activeTextView: NSTextView? {
        NSApp.keyWindow?.firstResponder as? NSTextView
    }

    static var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }
}

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    private struct WeakBoardStore {
        weak var store: BoardStore?
    }

    private var boardStores: [WeakBoardStore] = []

    func register(_ store: BoardStore) {
        boardStores.removeAll { $0.store == nil }
        guard !boardStores.contains(where: { $0.store === store }) else { return }
        boardStores.append(WeakBoardStore(store: store))
    }

    func unregister(_ store: BoardStore) {
        boardStores.removeAll { $0.store == nil || $0.store === store }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for store in boardStores.compactMap(\.store) {
            guard store.confirmDiscardingUnsavedChangesIfNeeded() else {
                return .terminateCancel
            }
        }

        return .terminateNow
    }
}
