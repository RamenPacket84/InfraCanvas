import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class TerraformSession: ObservableObject {
    let target: TerraformTarget
    @Published var advanced = false
    @Published var diagnostics = false
    @Published var destination = TerraformDestination.document
    @Published var options = TerraformDiagramOptions() {
        didSet {
            guard oldValue != options, analysis != nil else { return }
            generate(debounce: true)
        }
    }
    @Published private(set) var analysis: TerraformAnalysis?
    @Published private var completedPreview: TerraformPreview?
    // The options binding already invalidates the view. Block stale imports immediately
    // without publishing more changes inside SwiftUI's binding update.
    var preview: TerraformPreview? { task == nil ? completedPreview : nil }
    @Published private(set) var progress: String?
    @Published var error: TerraformPreviewError?
    private var task: Task<Void, Never>?

    init(target: TerraformTarget) { self.target = target }

    func read(_ url: URL) {
        cancel()
        analysis = nil
        error = nil
        progress = "Reading configuration and resolving dependencies…"
        task = Task {
            do {
                let value = try await Self.background { try TerraformAnalysis.load(url) }
                try Task.checkCancellation()
                analysis = value
                generate(debounce: false)
            } catch { fail(error) }
        }
    }

    private func generate(debounce: Bool) {
        guard let analysis else { return }
        task?.cancel()
        let settings = options
        task = Task {
            do {
                try Task.checkCancellation()
                completedPreview = nil
                error = nil
                progress = "Generating diagram and arranging components…"
                if debounce { try await Task.sleep(for: .milliseconds(200)) }
                let value = try await Self.background { try TerraformPreview(analysis: analysis, options: settings) }
                try Task.checkCancellation()
                task = nil
                completedPreview = value
                progress = nil
            } catch { fail(error) }
        }
    }

    private static func background<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    private func fail(_ failure: Error) {
        guard !Task.isCancelled else { return }
        task = nil
        progress = nil
        error = failure as? TerraformPreviewError ?? .invalid
    }

    func cancel() {
        task?.cancel()
        task = nil
        progress = nil
        analysis = nil
        completedPreview = nil
    }
}

/// AppKit also supports the document-less case, when there is no SwiftUI sheet host.
@MainActor
final class TerraformPresenter: NSObject, NSWindowDelegate {
    private weak var parent: NSWindow?
    private var panel: NSPanel?
    private var model: TerraformSession?
    private var openDocument: ((BoardStore) -> Void)?
    private var choosing = false

    func begin(store: BoardStore?, open: @escaping (BoardStore) -> Void) {
        guard !choosing else { return }
        if let panel { panel.makeKeyAndOrderFront(nil); return }
        parent = store == nil ? nil : NSApp.keyWindow
        guard parent?.attachedSheet == nil else { return }
        model = TerraformSession(target: TerraformTarget(store))
        openDocument = open
        choose()
    }

    private func choose() {
        guard !choosing, let model else { return }
        choosing = true
        let picker = NSOpenPanel()
        picker.title = "Import Terraform Configuration"
        picker.message = "Choose a project folder for all its .tf files, or one .tf file for that file only. Accessible local modules may also be included."
        picker.prompt = "Review"
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.resolvesAliases = false
        picker.allowedContentTypes = [UTType(filenameExtension: "tf") ?? .data, .folder]
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            guard let self else { return }
            choosing = false
            guard answer == .OK, let url = picker.url else {
                if panel == nil { finish() }
                return
            }
            if panel == nil { present(model) }
            model.read(url)
        }
        if let host = panel ?? parent {
            picker.beginSheetModal(for: host, completionHandler: completion)
        } else {
            picker.begin(completionHandler: completion)
        }
    }

    private func present(_ model: TerraformSession) {
        let view = TerraformImportSheet(model: model, choose: { [weak self] in self?.choose() },
            cancel: { [weak self] in self?.finish() }, apply: { [weak self] in self?.apply() })
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "Import Terraform Configuration"
        panel.delegate = self
        panel.contentViewController = NSHostingController(rootView: view)
        panel.setContentSize(NSSize(width: 760, height: 540))
        self.panel = panel
        if let parent { parent.beginSheet(panel) { [weak self] _ in
            if self?.panel === panel { self?.finish() }
        } } else {
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func apply() {
        guard !choosing, let model, let analysis = model.analysis, let preview = model.preview else { return }
        let fresh = model.destination == .document
        guard fresh || parent?.isVisible == true,
              let store = model.target.apply(preview.diagram, name: analysis.name, destination: model.destination)
        else {
            model.destination = .document
            model.error = .destination
            return
        }
        store.terraformReceipt = TerraformReceipt(preview)
        let open = openDocument
        let window = parent
        finish()
        if fresh { open?(store) } else { window?.makeKeyAndOrderFront(nil) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        finish()
        return false
    }

    private func finish() {
        model?.cancel()
        model = nil
        if let panel {
            self.panel = nil
            panel.delegate = nil
            panel.sheetParent?.endSheet(panel)
            panel.orderOut(nil)
        }
        parent = nil
        openDocument = nil
    }
}

struct TerraformImportSheet: View {
    @ObservedObject var model: TerraformSession
    let choose: () -> Void
    let cancel: () -> Void
    let apply: () -> Void
    @FocusState private var focusStyle: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "square.3.layers.3d").font(.title).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Import Terraform Configuration").font(.title2.weight(.semibold))
                    if let info = model.analysis {
                        Text([info.source, "\(info.input.fileCount) Terraform " + (info.input.fileCount == 1 ? "file" : "files"),
                              info.providers].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                Button("Choose Another…", action: choose).disabled(model.analysis == nil && model.progress != nil)
            }.padding(20)
            Divider()
            if let info = model.analysis {
                HStack(spacing: 0) {
                    summary(info).frame(width: 388)
                    Divider()
                    settings
                }
            } else {
                VStack(spacing: 14) {
                    if let error = model.error {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                        Text(error.message).multilineTextAlignment(.center).frame(maxWidth: 380)
                        Button("Choose Configuration…", action: choose)
                    } else {
                        ProgressView()
                        Text(model.progress ?? "Reading configuration…")
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "lock").accessibilityHidden(true)
                Text("Processed locally on your Mac. No Terraform installation or cloud credentials required.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Import", action: apply).keyboardShortcut(.defaultAction)
                    .disabled(model.preview?.diagram.board.nodes.isEmpty != false)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 760, height: 540)
        .onChange(of: model.analysis != nil) { _, ready in focusStyle = ready }
    }

    private func summary(_ info: TerraformAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Configuration Summary").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        metric("Resources", info.input.graph.resources.count)
                        metric("References", info.references)
                    }
                    GridRow {
                        metric("VPCs", info.vpcs)
                        metric("Subnets", info.subnets)
                    }
                    GridRow {
                        metric("Modules", info.input.modules.count)
                        metric("Unmapped types", model.preview?.unsupportedTypes)
                    }
                }
                Divider()
                if let failure = model.error {
                    Label(failure.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let preview = model.preview {
                    if preview.diagram.board.nodes.isEmpty {
                        Text(info.input.graph.resources.isEmpty
                             ? "No resources found. Check the configuration or select another folder."
                             : "All resources are excluded. Change the advanced options to include them.")
                    } else {
                        if let routes = preview.routes {
                            TerraformThumbnail(board: preview.diagram.board, routes: routes)
                                .frame(height: 142).clipShape(RoundedRectangle(cornerRadius: 6))
                                .accessibilityLabel("Read-only diagram preview")
                        }
                        Text("\(preview.components) components  ·  \(preview.zones) zones  ·  \(preview.diagram.board.edges.count) connections")
                            .font(.callout.weight(.medium))
                    }
                    Text("\(preview.diagram.filtered.count) filtered  ·  \(preview.diagram.collapsed.count) collapsed into associations or metadata")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let progress = model.progress {
                    HStack { ProgressView().controlSize(.small); Text(progress).font(.callout) }
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }.background(.background)
    }

    private func metric(_ label: String, _ count: Int?) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(count.map(String.init) ?? "—").monospacedDigit().fontWeight(.medium)
        }.accessibilityElement(children: .combine)
    }

    private var settings: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Diagram Style").font(.headline)
                    Picker("Diagram Style", selection: $model.options.mode) {
                        Text("Architecture View").tag(TerraformDiagramOptions.Mode.architecture)
                        Text("Dependency View").tag(TerraformDiagramOptions.Mode.dependency)
                    }.labelsHidden().pickerStyle(.segmented).focused($focusStyle)
                    Text(model.options.mode == .architecture
                         ? "Show services, network boundaries and meaningful infrastructure relationships."
                         : "Show Terraform references and ordering dependencies from each resource to its prerequisites.")
                        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text("Destination").font(.headline)
                    Picker("Destination", selection: $model.destination) {
                        Text("New Document").tag(TerraformDestination.document)
                        Text("New Page in Current Document").tag(TerraformDestination.page).disabled(model.target.current == nil)
                        Text("Current Board").tag(TerraformDestination.board).disabled(model.target.current == nil)
                    }.pickerStyle(.radioGroup).labelsHidden()
                    Divider()
                    DisclosureGroup("Advanced Options", isExpanded: $model.advanced) {
                        options.padding(.top, 8)
                    }.id("options")
                    if let preview = model.preview, !preview.notices.isEmpty {
                        Divider()
                        DisclosureGroup(isExpanded: $model.diagnostics) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(preview.notices.prefix(50).indices, id: \.self) { i in
                                    let item = preview.notices[i]
                                    Label {
                                        VStack(alignment: .leading) {
                                            Text(item.text).fixedSize(horizontal: false, vertical: true)
                                            if let source = item.source { Text(source).font(.caption).foregroundStyle(.secondary) }
                                        }
                                    } icon: {
                                        Image(systemName: item.error ? "xmark.octagon" : "exclamationmark.triangle")
                                            .foregroundStyle(item.error ? Color.red : .orange)
                                    }
                                }
                                if preview.notices.count > 50 { Text("Showing the first 50 diagnostics.").font(.caption) }
                            }.padding(.top, 8)
                        } label: {
                            Label(preview.noticeSummary + " · Import may be incomplete", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                        }.id("warnings")
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: model.advanced) { _, value in if value { scroll.scrollTo("options", anchor: .top) } }
                .onChange(of: model.diagnostics) { _, value in if value { scroll.scrollTo("warnings", anchor: .top) } }
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Automatically arrange components", isOn: $model.options.automaticallyArrange)
            Toggle("Group by VPC", isOn: $model.options.groupByVPC)
            Toggle("Group by subnet", isOn: $model.options.groupBySubnet)
            Toggle("Include security groups", isOn: $model.options.includeSecurityGroups)
            Toggle("Include IAM resources", isOn: $model.options.includeIAM)
            Toggle("Include data sources", isOn: $model.options.includeDataSources)
            Toggle("Include supporting resources", isOn: Binding(
                get: { model.options.includeSupportingResources ?? (model.options.mode == .dependency) },
                set: { model.options.includeSupportingResources = $0 }))
            Toggle("Show component subtitles", isOn: $model.options.includeSubtitles)
            Toggle("Show infrastructure associations", isOn: $model.options.showAssociations)
                .disabled(model.options.mode == .dependency)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TerraformThumbnail: NSViewRepresentable {
    let board: Board
    let routes: [UUID: ConnectorRoute]
    func makeNSView(context: Context) -> Thumbnail { Thumbnail() }
    func updateNSView(_ view: Thumbnail, context: Context) {
        view.renderer = BoardExportRenderer(board: board, routes: routes)
        view.needsDisplay = true
    }

    final class Thumbnail: NSView {
        var renderer: BoardExportRenderer?
        override func draw(_ dirtyRect: NSRect) {
            guard let renderer, let context = NSGraphicsContext.current?.cgContext else { return }
            NSColor.controlBackgroundColor.setFill()
            bounds.fill()
            let box = renderer.contentBounds
            let scale = min((bounds.width - 16) / box.width, (bounds.height - 16) / box.height)
            guard scale.isFinite, scale > 0 else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: bounds.midX, y: bounds.midY)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.midX, y: -box.midY)
            BoardRenderer.drawBoard(renderer.board, routes: renderer.routes, in: context)
        }
    }
}
