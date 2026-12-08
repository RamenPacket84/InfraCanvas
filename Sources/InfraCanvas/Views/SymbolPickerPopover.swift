import SwiftUI

struct SymbolPickerPopover: View {
    @Binding var selectedSymbol: String
    var tint: Color
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var customSymbolName = ""

    private struct SymbolEntry: Identifiable, Hashable {
        var name: String
        var keywords: String
        var id: String { name }
    }

    private static let catalog: [SymbolEntry] = {
        var seen: Set<String> = []
        var entries: [SymbolEntry] = []

        for template in ComponentTemplate.library {
            let symbol = template.symbolName
            if seen.insert(symbol).inserted {
                entries.append(
                    SymbolEntry(
                        name: symbol,
                        keywords: "\(template.title) \(template.subtitle) \(template.category.rawValue) \(symbol)".lowercased()
                    )
                )
            }
        }

        let extras: [(String, String)] = [
            ("bolt.shield", "security power shield"),
            ("cpu.fill", "compute processor chip"),
            ("externaldrive.connected.to.line.below", "nas storage network drive"),
            ("terminal", "cli shell bash ssh"),
            ("chevron.left.forwardslash.chevron.right", "code developer api"),
            ("cube.transparent", "microservice container pod"),
            ("point.topleft.down.to.point.bottomright.curvepath", "workflow route path"),
            ("rectangle.split.3x1", "swimlane columns tier"),
            ("building", "office datacenter site")
        ]

        for (name, keywords) in extras where SymbolCatalog.isAvailable(name) && seen.insert(name).inserted {
            entries.append(SymbolEntry(name: name, keywords: "\(keywords) \(name)".lowercased()))
        }

        return entries
    }()

    private var filteredSymbols: [SymbolEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return Self.catalog }
        return Self.catalog.filter { $0.keywords.contains(query) }
    }

    private let columns = Array(repeating: GridItem(.fixed(36), spacing: 8), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search symbols", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))

            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(filteredSymbols) { entry in
                        Button {
                            selectedSymbol = entry.name
                            dismiss()
                        } label: {
                            SafeSymbolImage(name: entry.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(selectedSymbol == entry.name ? .white : tint)
                                .frame(width: 34, height: 34)
                                .background(
                                    selectedSymbol == entry.name ? tint : tint.opacity(0.11),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(entry.name)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: 220)

            Divider()

            HStack(spacing: 6) {
                TextField("Custom SF Symbol name", text: $customSymbolName)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onSubmit {
                        applyCustomSymbol()
                    }
                Button("Use") {
                    applyCustomSymbol()
                }
                .disabled(customSymbolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .frame(width: 324)
        .onAppear {
            customSymbolName = selectedSymbol
        }
    }

    private func applyCustomSymbol() {
        let trimmed = customSymbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        selectedSymbol = trimmed
        dismiss()
    }
}
