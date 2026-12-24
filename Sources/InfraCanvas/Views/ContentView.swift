import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var boardStore: BoardStore

    var body: some View {
        NavigationSplitView {
            ComponentPaletteView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } content: {
            CanvasWorkspaceView()
                .navigationSplitViewColumnWidth(min: 620, ideal: 820)
        } detail: {
            InspectorView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        }
        .toolbar {
            InfraToolbar()
        }
        .background {
            WindowCloseGuard(
                isDocumentEdited: boardStore.isDirty,
                representedURL: boardStore.fileURL,
                shouldClose: {
                    boardStore.confirmDiscardingUnsavedChangesIfNeeded()
                },
                onTextInputFocusChanged: { isEditingText in
                    if boardStore.isTextInputFocused != isEditingText {
                        boardStore.isTextInputFocused = isEditingText
                    }
                }
            )
            .frame(width: 0, height: 0)
        }
        .onAppear {
            boardStore.validateSymbolAvailabilityIfNeeded()
        }
        .sheet(isPresented: $boardStore.isShowingTemplateGallery) {
            TemplateGallerySheet()
                .environmentObject(boardStore)
        }
        .sheet(isPresented: $boardStore.isShowingMermaidImport) {
            MermaidImportSheet()
                .environmentObject(boardStore)
        }
        .sheet(isPresented: $boardStore.isShowingAIHelp) {
            AIHelpSheet()
                .environmentObject(boardStore)
        }
    }
}
