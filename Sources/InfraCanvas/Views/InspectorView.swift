import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var boardStore: BoardStore
    @FocusState private var focusedTextEdit: InspectorTextEdit?
    @State private var showingSymbolPicker = false

    var body: some View {
        Form {
            if let group = boardStore.selectedGroup {
                Section("Group") {
                    TextField(
                        "Name",
                        text: Binding(
                            get: { group.name },
                            set: { boardStore.updateSelectedGroup(name: $0, inspectorTextEdit: .groupName(group.id)) }
                        )
                    )
                    .focused($focusedTextEdit, equals: .groupName(group.id))

                    LabeledContent("Components", value: group.nodeIDs.count.formatted())

                    Toggle(
                        "Show Visual Frame",
                        isOn: Binding(
                            get: { group.showsFrame },
                            set: { boardStore.updateSelectedGroup(showsFrame: $0) }
                        )
                    )

                    colorSwatchRow(selectedTint: group.tint) { tint in
                        boardStore.updateSelectedGroup(tint: tint)
                    }
                }

                Section("Arrange") {
                    arrangeControls
                }

                Section {
                    Button("Ungroup") {
                        boardStore.ungroupSelection()
                    }
                }
            } else if let node = boardStore.selectedNode {
                Section("Component") {
                    TextField(
                        "Title",
                        text: Binding(
                            get: { node.title },
                            set: { boardStore.updateSelectedNode(title: $0, inspectorTextEdit: .node(node.id, .title)) }
                        )
                    )
                    .focused($focusedTextEdit, equals: .node(node.id, .title))

                    TextField(
                        "Subtitle",
                        text: Binding(
                            get: { node.subtitle },
                            set: { boardStore.updateSelectedNode(subtitle: $0, inspectorTextEdit: .node(node.id, .subtitle)) }
                        )
                    )
                    .focused($focusedTextEdit, equals: .node(node.id, .subtitle))

                    HStack {
                        Text("Symbol")
                        Spacer()
                        Button {
                            showingSymbolPicker = true
                        } label: {
                            HStack(spacing: 6) {
                                SafeSymbolImage(name: node.symbolName)
                                    .foregroundStyle(node.tint.color)
                                Text("Choose...")
                                    .font(.callout)
                            }
                        }
                        .popover(isPresented: $showingSymbolPicker, arrowEdge: .leading) {
                            SymbolPickerPopover(
                                selectedSymbol: Binding(
                                    get: { node.symbolName },
                                    set: { boardStore.updateSelectedNode(symbolName: $0) }
                                ),
                                tint: node.tint.color
                            )
                        }
                    }
                }

                Section("Appearance") {
                    Picker(
                        "Shape",
                        selection: Binding(
                            get: { node.shape },
                            set: { boardStore.updateSelectedNode(shape: $0) }
                        )
                    ) {
                        ForEach(NodeShape.allCases) { shape in
                            Label(shape.title, systemImage: shape.symbolName)
                                .tag(shape)
                        }
                    }

                    Picker(
                        "Fill",
                        selection: Binding(
                            get: { node.fillStyle },
                            set: { boardStore.updateSelectedNode(fillStyle: $0) }
                        )
                    ) {
                        ForEach(NodeFillStyle.allCases) { fill in
                            Text(fill.title).tag(fill)
                        }
                    }

                    Picker(
                        "Border",
                        selection: Binding(
                            get: { node.borderStyle },
                            set: { boardStore.updateSelectedNode(borderStyle: $0) }
                        )
                    ) {
                        ForEach(NodeBorderStyle.allCases) { border in
                            Text(border.title).tag(border)
                        }
                    }

                    Toggle(
                        "Drop Shadow",
                        isOn: Binding(
                            get: { node.hasShadow },
                            set: { boardStore.updateSelectedNode(hasShadow: $0) }
                        )
                    )

                    colorSwatchRow(selectedTint: node.tint) { tint in
                        boardStore.updateSelectedNode(tint: tint)
                    }
                }

                Section("Notes") {
                    TextEditor(
                        text: Binding(
                            get: { node.notes },
                            set: { boardStore.updateSelectedNode(notes: $0, inspectorTextEdit: .node(node.id, .notes)) }
                        )
                    )
                    .focused($focusedTextEdit, equals: .node(node.id, .notes))
                    .font(.body)
                    .frame(minHeight: 96)
                }

                Section("Shape Data") {
                    ForEach(node.metadata) { field in
                        HStack(spacing: 6) {
                            TextField(
                                "Key",
                                text: Binding(
                                    get: { field.key },
                                    set: { boardStore.updateMetadataField(nodeID: node.id, fieldID: field.id, key: $0) }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 92)

                            TextField(
                                "Value",
                                text: Binding(
                                    get: { field.value },
                                    set: { boardStore.updateMetadataField(nodeID: node.id, fieldID: field.id, value: $0) }
                                )
                            )
                            .textFieldStyle(.roundedBorder)

                            if let url = externalURL(from: field.value) {
                                Button {
                                    NSWorkspace.shared.open(url)
                                } label: {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .help("Open \(url.absoluteString)")
                            }

                            Button {
                                boardStore.removeMetadataField(nodeID: node.id, fieldID: field.id)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove field")
                        }
                    }

                    Button {
                        boardStore.addMetadataField(to: node.id, key: "Owner", value: "")
                    } label: {
                        Label("Add Field", systemImage: "plus")
                    }
                }

                Section("Visibility & Lock") {
                    Toggle(
                        "Locked",
                        isOn: Binding(
                            get: { node.isLocked },
                            set: { boardStore.setLocked($0, for: [node.id]) }
                        )
                    )
                    Toggle(
                        "Hidden",
                        isOn: Binding(
                            get: { node.isHidden },
                            set: { boardStore.setHidden($0, for: [node.id]) }
                        )
                    )
                }

                Section("Geometry") {
                    HStack(spacing: 10) {
                        geometryField(label: "X", value: node.x) { newX in
                            boardStore.updateSelectedNodeGeometry(x: newX)
                        }
                        geometryField(label: "Y", value: node.y) { newY in
                            boardStore.updateSelectedNodeGeometry(y: newY)
                        }
                    }
                    HStack(spacing: 10) {
                        geometryField(label: "W", value: node.width) { newWidth in
                            boardStore.updateSelectedNodeGeometry(width: newWidth)
                        }
                        geometryField(label: "H", value: node.height) { newHeight in
                            boardStore.updateSelectedNodeGeometry(height: newHeight)
                        }
                    }
                }
            } else if boardStore.hasMultipleSelectedNodes {
                Section("Selection") {
                    LabeledContent("Components", value: boardStore.selectedNodeIDs.count.formatted())
                }

                Section("Bulk Style") {
                    colorSwatchRow(selectedTint: commonTint) { tint in
                        boardStore.updateSelectedNodes(tint: tint)
                    }

                    Menu("Apply Shape") {
                        ForEach(NodeShape.allCases) { shape in
                            Button {
                                boardStore.updateSelectedNodes(shape: shape)
                            } label: {
                                Label(shape.title, systemImage: shape.symbolName)
                            }
                        }
                    }

                    Menu("Apply Fill") {
                        ForEach(NodeFillStyle.allCases) { fill in
                            Button(fill.title) {
                                boardStore.updateSelectedNodes(fillStyle: fill)
                            }
                        }
                    }

                    Menu("Apply Border") {
                        ForEach(NodeBorderStyle.allCases) { border in
                            Button(border.title) {
                                boardStore.updateSelectedNodes(borderStyle: border)
                            }
                        }
                    }
                }

                Section("Arrange") {
                    arrangeControls

                    HStack(spacing: 8) {
                        Button("Match Width") {
                            boardStore.matchSelectedNodesSize(.horizontal)
                        }
                        Button("Match Height") {
                            boardStore.matchSelectedNodesSize(.vertical)
                        }
                    }
                }

                Section {
                    Button("Group Selection") {
                        boardStore.groupSelectedNodes()
                    }
                    .disabled(!boardStore.canGroupSelectedNodes)
                }
            } else if let edge = boardStore.selectedEdge {
                Section("Connector") {
                    TextField(
                        "Label",
                        text: Binding(
                            get: { edge.label },
                            set: { boardStore.updateSelectedEdge(label: $0, inspectorTextEdit: .edgeLabel(edge.id)) }
                        )
                    )
                    .focused($focusedTextEdit, equals: .edgeLabel(edge.id))

                    Toggle(
                        "Show Label",
                        isOn: Binding(
                            get: { edge.showsLabel },
                            set: { boardStore.updateSelectedEdge(showsLabel: $0) }
                        )
                    )
                }

                Section("Routing & Arrows") {
                    Picker(
                        "Type",
                        selection: Binding(
                            get: { edge.kind },
                            set: { boardStore.updateSelectedEdge(kind: $0) }
                        )
                    ) {
                        ForEach(ConnectorKind.allCases) { kind in
                            Label(kind.title, systemImage: kind.symbolName)
                                .tag(kind)
                        }
                    }

                    Picker(
                        "Style",
                        selection: Binding(
                            get: { edge.style },
                            set: { boardStore.updateSelectedEdge(style: $0) }
                        )
                    ) {
                        ForEach(ConnectorStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(
                        "Start Cap",
                        selection: Binding(
                            get: { edge.startArrow },
                            set: { boardStore.updateSelectedEdge(startArrow: $0) }
                        )
                    ) {
                        ForEach(ConnectorArrowStyle.allCases) { arrow in
                            Text(arrow.title).tag(arrow)
                        }
                    }

                    Picker(
                        "End Cap",
                        selection: Binding(
                            get: { edge.endArrow },
                            set: { boardStore.updateSelectedEdge(endArrow: $0) }
                        )
                    ) {
                        ForEach(ConnectorArrowStyle.allCases) { arrow in
                            Text(arrow.title).tag(arrow)
                        }
                    }

                    Button("Reverse Direction") {
                        boardStore.reverseSelectedEdge()
                    }

                    if edge.manualRoute != nil {
                        Button("Reset to Automatic Route") {
                            boardStore.setManualRoute(nil, for: edge.id)
                        }
                    }
                }

                Section("Endpoints") {
                    LabeledContent("From", value: nodeTitle(for: edge.sourceNodeID))
                    LabeledContent("To", value: nodeTitle(for: edge.targetNodeID))
                }
            } else {
                Section("Board") {
                    Toggle(
                        "Show Grid",
                        isOn: Binding(
                            get: { boardStore.board.backgroundStyle == .grid },
                            set: { boardStore.setBackgroundStyle($0 ? .grid : .solid) }
                        )
                    )

                    Toggle(
                        "Connector Line Jumps",
                        isOn: Binding(
                            get: { boardStore.board.lineJumpsEnabled },
                            set: { boardStore.setLineJumpsEnabled($0) }
                        )
                    )
                }

                Section {
                    ContentUnavailableView(
                        "No Selection",
                        systemImage: boardStore.activeTool == .connect ? "point.3.connected.trianglepath.dotted" : "cursorarrow",
                        description: Text(emptyStateDescription)
                    )
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Inspector")
        .onChange(of: focusedTextEdit) { _, newValue in
            boardStore.endInspectorTextEditing()
            boardStore.isTextInputFocused = newValue != nil
        }
        .onDisappear {
            boardStore.endInspectorTextEditing()
            boardStore.isTextInputFocused = false
        }
    }

    private var commonTint: NodeTint? {
        let tints = Set(boardStore.selectedNodes.map(\.tint))
        return tints.count == 1 ? tints.first : nil
    }

    private var emptyStateDescription: String {
        if boardStore.activeTool == .connect {
            "Click a source component, then click a target component."
        } else {
            "Select a component or connector on the canvas to edit it."
        }
    }

    @ViewBuilder
    private func colorSwatchRow(selectedTint: NodeTint?, onSelect: @escaping (NodeTint) -> Void) -> some View {
        HStack(spacing: 8) {
            Text("Color")
            Spacer()
            ForEach(NodeTint.allCases) { tint in
                Button {
                    onSelect(tint)
                } label: {
                    Circle()
                        .fill(tint.color)
                        .frame(width: 18, height: 18)
                        .overlay {
                            if selectedTint == tint {
                                Circle()
                                    .strokeBorder(.white, lineWidth: 2)
                                    .padding(2)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(tint.rawValue.capitalized)
                .accessibilityLabel(tint.rawValue.capitalized)
            }
        }
    }

    @ViewBuilder
    private func geometryField(label: String, value: Double, onCommit: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 14, alignment: .leading)
            TextField(
                label,
                value: Binding(
                    get: { value.rounded() },
                    set: { onCommit($0) }
                ),
                format: .number.precision(.fractionLength(0))
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(.callout, design: .rounded).monospacedDigit())
        }
    }

    private var arrangeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Button {
                        boardStore.alignSelectedNodes(.left)
                    } label: {
                        Image(systemName: "align.horizontal.left")
                    }
                    .help("Align Left")

                    Button {
                        boardStore.alignSelectedNodes(.horizontalCenter)
                    } label: {
                        Image(systemName: "align.horizontal.center")
                    }
                    .help("Align Center")

                    Button {
                        boardStore.alignSelectedNodes(.right)
                    } label: {
                        Image(systemName: "align.horizontal.right")
                    }
                    .help("Align Right")
                }

                GridRow {
                    Button {
                        boardStore.alignSelectedNodes(.top)
                    } label: {
                        Image(systemName: "align.vertical.top")
                    }
                    .help("Align Top")

                    Button {
                        boardStore.alignSelectedNodes(.verticalMiddle)
                    } label: {
                        Image(systemName: "align.vertical.center")
                    }
                    .help("Align Middle")

                    Button {
                        boardStore.alignSelectedNodes(.bottom)
                    } label: {
                        Image(systemName: "align.vertical.bottom")
                    }
                    .help("Align Bottom")
                }
            }

            HStack {
                Button {
                    boardStore.distributeSelectedNodes(.horizontal)
                } label: {
                    Image(systemName: "arrow.left.and.right")
                }
                .help("Distribute Horizontally")
                .disabled(!boardStore.canDistributeSelectedNodes)

                Button {
                    boardStore.distributeSelectedNodes(.vertical)
                } label: {
                    Image(systemName: "arrow.up.and.down")
                }
                .help("Distribute Vertically")
                .disabled(!boardStore.canDistributeSelectedNodes)
            }
        }
    }

    private func nodeTitle(for id: DiagramNode.ID) -> String {
        boardStore.board.nodes.first { $0.id == id }?.title ?? "Missing component"
    }

    private func externalURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://") else {
            return nil
        }
        return URL(string: trimmed)
    }
}
