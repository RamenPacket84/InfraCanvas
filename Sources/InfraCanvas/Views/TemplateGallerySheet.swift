import SwiftUI

struct TemplateGallerySheet: View {
    @EnvironmentObject private var boardStore: BoardStore
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.adaptive(minimum: 220), spacing: 14)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("New from Template")
                        .font(.title2.weight(.semibold))
                    Text("Choose a starter architecture, network topology, or workflow diagram.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(BoardTemplates.all) { template in
                        Button {
                            dismiss()
                            boardStore.loadTemplate(template)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    SafeSymbolImage(name: template.symbolName)
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(template.tint.color)
                                        .frame(width: 38, height: 38)
                                        .background(template.tint.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(template.title)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        let pageCount = template.makePages().count
                                        Text(pageCount > 1 ? "\(pageCount) pages" : "Single page")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }

                                Text(template.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)

                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }
}

struct MermaidImportSheet: View {
    @EnvironmentObject private var boardStore: BoardStore
    @Environment(\.dismiss) private var dismiss
    @State private var mermaidSource = """
    flowchart LR
        client([Clients]) -->|HTTPS| lb[Load Balancer]
        subgraph core["Core Services"]
            lb --> api(API Server)
            api --> db[(Primary DB)]
            api -.-> cache(Redis Cache)
        end
    """
    @State private var intoNewPage = false

    private var previewStats: (nodes: Int, edges: Int) {
        let board = MermaidCodec.importMermaid(mermaidSource)
        return (board.nodes.count, board.edges.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Import from Mermaid")
                        .font(.title2.weight(.semibold))
                    Text("Paste a Mermaid flowchart (`flowchart LR` / `graph TD`) to generate and auto-layout nodes and connectors.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            TextEditor(text: $mermaidSource)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 220)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                )

            HStack {
                Toggle("Import into a new page", isOn: $intoNewPage)
                Spacer()
                let stats = previewStats
                Text("\(stats.nodes) components, \(stats.edges) connectors detected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Import Diagram") {
                    boardStore.importMermaid(mermaidSource, intoNewPage: intoNewPage)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(previewStats.nodes == 0)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }
}
