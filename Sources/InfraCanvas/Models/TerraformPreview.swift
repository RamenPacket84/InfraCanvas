import Foundation
import TerraformImport

extension TerraformDiagramResult {
    var isUsable: Bool {
        guard !board.nodes.isEmpty, board.edges.allSatisfy({ $0.sourceNodeID != $0.targetNodeID }) else {
            return false
        }
        return (try? BoardDocumentValidator.validate(nodes: board.nodes, edges: board.edges, groups: board.groups)) != nil
    }
}

enum TerraformDestination: Hashable {
    case document, page, board
}

/// A window may load a different document (even one with identical page IDs) while work runs.
@MainActor
final class TerraformTarget {
    private weak var store: BoardStore?
    private let session: UUID?
    private let page: UUID?

    init(_ store: BoardStore?) {
        self.store = store
        session = store?.documentSession
        page = store?.board.id
    }

    var current: BoardStore? {
        guard let store, store.documentSession == session, store.board.id == page else { return nil }
        return store
    }

    func apply(_ result: TerraformDiagramResult, name: String, destination: TerraformDestination) -> BoardStore? {
        guard result.isUsable else { return nil }
        if destination == .document {
            let new = BoardStore(board: Board(name: name, nodes: [], edges: []))
            guard new.insertTerraformDiagram(result) else { return nil }
            return new
        }
        guard let current, current.insertTerraformDiagram(result, intoNewPage: destination == .page, projectName: name)
        else { return nil }
        return current
    }
}

struct TerraformNotice: Sendable {
    let text: String
    let source: String?
    let error: Bool

    init(_ text: String, location: TerraformLocation? = nil, error: Bool = false) {
        self.text = text
        self.error = error
        source = location.flatMap { location in
            TerraformDisplay.safe(.string((location.file as NSString).lastPathComponent)).map { "\($0) · line \(location.line)" }
        }
    }

    init(_ diagnostic: TerraformDiagnostic) {
        let text = switch diagnostic.code {
        case .syntax: "Check the Terraform syntax. Some blocks may be missing."
        case .unsupportedExpression: "An expression could not be evaluated locally."
        case .unsupportedBlock: "An unsupported block was skipped."
        case .invalidAttribute: "An attribute could not be resolved."
        case .duplicate: "A duplicate declaration was skipped."
        case .unresolvedConditional: "A condition could not be resolved. Possible references remain in Dependency View."
        case .unresolvedReference: "A reference could not be linked to a resource."
        case .circularDependency: "A dependency cycle may affect layout."
        case .recursiveModule: "A recursive module call was skipped."
        case .unavailableModule: "A local module is missing or outside the accessible project."
        case .externalModule: "An external module was skipped. Remote modules are never downloaded."
        case .unreadableFile: "A file could not be read. Check permissions, file size and symbolic links."
        case .unresolvedExpansion: "A count or for_each value is unknown. A single placeholder may appear."
        case .expansionLimit: "The resource or module expansion limit was reached."
        case .evaluationLimit: "The evaluation limit was reached. Some references may be missing."
        }
        self.init(text, location: diagnostic.location, error: diagnostic.severity == .error)
    }
}

struct TerraformAnalysis: Sendable {
    let input: TerraformImportResult
    let name: String
    let source: String
    let providers: String
    let vpcs: Int
    let subnets: Int
    let references: Int
    let notices: [TerraformNotice]

    static func load(_ url: URL) throws -> Self {
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        guard isDirectory || url.pathExtension == "tf" else { throw TerraformPreviewError.unsupported }
        let input = try TerraformImporter.load(url)
        try Task.checkCancellation()
        guard input.fileCount > 0 else {
            throw input.diagnostics.isEmpty ? TerraformPreviewError.empty : TerraformPreviewError.unreadable
        }
        return Self(input: input, url: url, directory: isDirectory)
    }

    private init(input: TerraformImportResult, url: URL, directory: Bool) {
        self.input = input
        let title = (directory ? url : url.deletingPathExtension()).lastPathComponent
        name = TerraformDisplay.safe(.string(title)) ?? "Terraform"
        source = directory ? name : name + ".tf"
        let resources = input.graph.resources
        let providers = Set(resources.map(\.provider) + input.modules.flatMap { module in
            module.declarations.filter { $0.kind == "provider" }.compactMap { $0.labels.first }
        })
        self.providers = providers.compactMap { TerraformDisplay.safe(.string($0))?.uppercased() }.sorted().joined(separator: ", ")
        vpcs = resources.filter { $0.mode == .managed && $0.type == "aws_vpc" }.count
        subnets = resources.filter { $0.mode == .managed && $0.type == "aws_subnet" }.count
        references = input.graph.edges.lazy.filter { $0.kind != .unresolved }.count
        var messages = input.diagnostics.map(TerraformNotice.init)
        for module in input.modules where module.path.isEmpty {
            for variable in module.declarations where variable.kind == "variable" && variable.attributes["default"] == nil {
                messages.append(.init("An input variable has no default. Values that depend on it may be unavailable.",
                                      location: variable.location))
            }
        }
        notices = messages
    }
}

enum TerraformPreviewError: Error {
    case unsupported, empty, unreadable, invalid, destination
    var message: String {
        switch self {
        case .unsupported: "Select a project folder or a file with the .tf extension."
        case .empty: "No Terraform files found. Choose a folder containing .tf files."
        case .unreadable: "Couldn’t read the configuration. Check file access and select the project folder again."
        case .invalid: "Couldn’t generate a diagram. Check the configuration or choose another project."
        case .destination: "The original document or page is no longer available. Import into a new document instead."
        }
    }
}

/// Only a short, sanitized receipt survives dismissal of the preview.
struct TerraformReceipt: Identifiable {
    let id = UUID()
    let status: String
    let details: String
    let hasWarnings: Bool

    init(_ preview: TerraformPreview) {
        status = "Imported \(preview.diagram.board.nodes.count) shapes · \(preview.diagram.board.edges.count) connections"
        hasWarnings = !preview.notices.isEmpty
        details = ([preview.noticeSummary] + preview.notices.prefix(50).map {
            [$0.text, $0.source].compactMap { $0 }.joined(separator: "\n")
        }).joined(separator: "\n\n")
    }
}

struct TerraformPreview: Sendable {
    let diagram: TerraformDiagramResult
    let zones: Int
    let unsupportedTypes: Int
    let notices: [TerraformNotice]
    let routes: [UUID: ConnectorRoute]?
    var noticeSummary: String {
        let errors = notices.filter(\.error).count
        let warnings = notices.count - errors
        return [errors > 0 ? "\(errors) " + (errors == 1 ? "error" : "errors") : nil,
                warnings > 0 ? "\(warnings) " + (warnings == 1 ? "warning" : "warnings") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var components: Int { diagram.board.nodes.count - zones }

    init(analysis: TerraformAnalysis, options: TerraformDiagramOptions) throws {
        let result = try TerraformDiagramBuilder.build(analysis.input, options: options)
        try Task.checkCancellation()
        guard result.board.nodes.isEmpty || result.isUsable else { throw TerraformPreviewError.invalid }
        diagram = result
        zones = result.board.nodes.filter { $0.shape == .container }.count
        let generic = result.unmapped.filter { result.nodeIDs[$0] != nil }
        unsupportedTypes = Set(generic.compactMap { analysis.input.graph.resource(at: $0)?.type }).count
        var messages = analysis.notices
        if !generic.isEmpty {
            messages.append(.init("Generic components: \(generic.count). Unmapped resource types: \(unsupportedTypes)."))
        }
        notices = messages
        // Routing is synchronous. Bound work for an optional thumbnail.
        routes = result.board.nodes.count <= 80 && result.board.edges.count <= 100
            ? BoardRouteCache.computeRoutes(for: result.board) : nil
        try Task.checkCancellation()
    }
}
