import SwiftUI

struct PageTabBarView: View {
    @EnvironmentObject private var boardStore: BoardStore
    @State private var renamingPageIndex: Int?
    @State private var draftPageName = ""

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(boardStore.pages.enumerated()), id: \.element.id) { index, page in
                        let isActive = index == boardStore.activePageIndex
                        if renamingPageIndex == index {
                            TextField("Page Name", text: $draftPageName)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .frame(width: 120)
                                .onSubmit {
                                    commitRename(at: index)
                                }
                        } else {
                            Button {
                                boardStore.selectPage(at: index)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(page.name)
                                        .font(.caption.weight(isActive ? .semibold : .regular))
                                        .lineLimit(1)
                                    if page.nodes.count > 0 {
                                        Text("\(page.nodes.count)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    isActive ? Color.accentColor.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(
                                            isActive ? Color.accentColor.opacity(0.5) : Color(nsColor: .separatorColor).opacity(0.35),
                                            lineWidth: 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                draftPageName = page.name
                                renamingPageIndex = index
                            })
                            .contextMenu {
                                Button("Rename Page...") {
                                    draftPageName = page.name
                                    renamingPageIndex = index
                                }
                                Button("Duplicate Page") {
                                    boardStore.selectPage(at: index)
                                    boardStore.duplicateActivePage()
                                }
                                if boardStore.pages.count > 1 {
                                    Divider()
                                    Button("Delete Page", role: .destructive) {
                                        boardStore.deletePage(at: index)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Button {
                boardStore.addPage()
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help("Add a new page to this document")
            .accessibilityLabel("Add Page")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func commitRename(at index: Int) {
        boardStore.renamePage(at: index, to: draftPageName)
        renamingPageIndex = nil
    }
}
