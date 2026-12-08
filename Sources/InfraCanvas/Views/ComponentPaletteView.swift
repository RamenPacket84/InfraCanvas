import SwiftUI

struct ComponentPaletteView: View {
    private enum SidebarMode: String, CaseIterable, Identifiable {
        case catalog = "Catalog"
        case outline = "Outline"
        var id: String { rawValue }
    }

    @EnvironmentObject private var boardStore: BoardStore
    @State private var sidebarMode: SidebarMode = .catalog
    @State private var searchText = ""
    @State private var selectedCategory: ComponentCategory?

    private var groupedTemplates: [(ComponentCategory, [ComponentTemplate])] {
        ComponentCategory.allCases.map { category in
            (category, filteredTemplates.filter { $0.category == category })
        }
        .filter { !$0.1.isEmpty }
    }

    private var filteredTemplates: [ComponentTemplate] {
        ComponentTemplate.library.filter { template in
            let matchesCategory = selectedCategory == nil || template.category == selectedCategory
            let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchesSearch = trimmedSearch.isEmpty || template.searchText.contains(trimmedSearch)
            return matchesCategory && matchesSearch
        }
    }

    private var filteredOutlineNodes: [DiagramNode] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ordered = boardStore.board.nodes.reversed()
        guard !trimmed.isEmpty else { return Array(ordered) }
        return ordered.filter { node in
            node.title.lowercased().contains(trimmed)
                || node.subtitle.lowercased().contains(trimmed)
                || node.notes.lowercased().contains(trimmed)
        }
    }

    var body: some View {
        List {
            Section {
                Text(boardStore.board.name)
                    .font(.headline)
                    .lineLimit(2)
                HStack {
                    Text("\(boardStore.board.nodes.count) components")
                    if boardStore.pages.count > 1 {
                        Text("• \(boardStore.pages.count) pages")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Picker("Sidebar Mode", selection: $sidebarMode) {
                    ForEach(SidebarMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if sidebarMode == .catalog {
                catalogSections
            } else {
                outlineSections
            }
        }
        .navigationTitle(sidebarMode == .catalog ? "Components" : "Outline")
        .searchable(
            text: $searchText,
            placement: .sidebar,
            prompt: sidebarMode == .catalog ? "Search components" : "Filter board items"
        )
    }

    @ViewBuilder
    private var catalogSections: some View {
        Section("Catalog") {
            Picker("Category", selection: $selectedCategory) {
                Text("All Components")
                    .tag(ComponentCategory?.none)

                ForEach(ComponentCategory.allCases) { category in
                    Text(category.rawValue)
                        .tag(ComponentCategory?.some(category))
                }
            }
            .pickerStyle(.menu)

            HStack {
                Label(ComponentTemplate.library.count.formatted(), systemImage: "square.grid.2x2")
                Spacer()
                Text("templates")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }

        ForEach(groupedTemplates, id: \.0.id) { category, templates in
            Section("\(category.rawValue) (\(templates.count))") {
                ForEach(templates) { template in
                    Button {
                        boardStore.addNode(from: template)
                    } label: {
                        PaletteRow(template: template)
                    }
                    .buttonStyle(.plain)
                    .help("Click to add or drag \(template.title) onto the canvas")
                    .onDrag {
                        NSItemProvider(object: template.dragString as NSString)
                    }
                }
            }
        }

        if filteredTemplates.isEmpty {
            ContentUnavailableView(
                "No Components",
                systemImage: "magnifyingglass",
                description: Text("Try another search or category.")
            )
        }
    }

    @ViewBuilder
    private var outlineSections: some View {
        let hiddenCount = boardStore.board.nodes.filter(\.isHidden).count
        if hiddenCount > 0 {
            Section {
                Button("Show All Hidden (\(hiddenCount))") {
                    boardStore.showAllHiddenNodes()
                }
                .font(.caption)
            }
        }

        if filteredOutlineNodes.isEmpty {
            ContentUnavailableView(
                "No Items on Page",
                systemImage: "square.3.layers.3d",
                description: Text("Add components from the Catalog or start from a template.")
            )
        } else {
            Section("Layers (\(filteredOutlineNodes.count))") {
                ForEach(filteredOutlineNodes) { node in
                    HStack(spacing: 8) {
                        Button {
                            boardStore.focusNode(node.id)
                        } label: {
                            HStack(spacing: 8) {
                                SafeSymbolImage(name: node.symbolName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(node.tint.color)
                                    .frame(width: 22, height: 22)
                                    .background(node.tint.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(node.title)
                                        .font(.callout)
                                        .foregroundStyle(node.isHidden ? .secondary : .primary)
                                        .lineLimit(1)
                                    Text(node.shape.title)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            boardStore.toggleLock(for: node.id)
                        } label: {
                            Image(systemName: node.isLocked ? "lock.fill" : "lock.open")
                                .font(.caption)
                                .foregroundStyle(node.isLocked ? Color.accentColor : Color.secondary.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                        .help(node.isLocked ? "Unlock component" : "Lock component")

                        Button {
                            boardStore.toggleHidden(for: node.id)
                        } label: {
                            Image(systemName: node.isHidden ? "eye.slash" : "eye")
                                .font(.caption)
                                .foregroundStyle(node.isHidden ? Color.orange : Color.secondary.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                        .help(node.isHidden ? "Show component" : "Hide component")
                    }
                    .padding(.vertical, 2)
                    .listRowBackground(
                        boardStore.selectedNodeIDs.contains(node.id)
                            ? Color.accentColor.opacity(0.14)
                            : Color.clear
                    )
                }
            }
        }
    }
}

private struct PaletteRow: View {
    var template: ComponentTemplate

    var body: some View {
        HStack(spacing: 10) {
            SafeSymbolImage(name: template.symbolName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(template.tint.color)
                .frame(width: 28, height: 28)
                .background(template.tint.color.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                Text(template.title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                Text(template.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
    }
}
