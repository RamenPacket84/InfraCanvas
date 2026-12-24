import Foundation

/// Validate before installing any decoded content, including inactive pages.
/// The legacy board mirrors a page, and duplicated pages can share object IDs.
enum BoardDocumentValidator {
    enum Failure: String, LocalizedError {
        case unreadable = "The file does not contain a readable InfraCanvas document."
        case invalidVersion = "The document has an invalid format version."
        case duplicatePage = "The document contains duplicate page identifiers."
        case invalidPage = "The selected page does not exist in this document."
        case duplicateNode = "A page contains duplicate component identifiers."
        case duplicateField = "A component contains duplicate Shape Data field identifiers."
        case invalidGeometry = "A component has an invalid position or size."
        case duplicateEdge = "A page contains duplicate connector identifiers."
        case invalidEndpoint = "A connector refers to a missing component."
        case invalidRoute = "A connector has an invalid waypoint."
        case duplicateGroup = "A page contains duplicate group identifiers."
        case invalidGroup = "A group must contain at least two components from its own page."

        var errorDescription: String? { rawValue }
    }

    static func validate(_ document: BoardDocument) throws {
        guard document.schemaVersion > 0 else { throw Failure.invalidVersion }
        guard document.schemaVersion <= BoardDocument.currentSchemaVersion else {
            throw BoardDocumentError.unsupportedSchemaVersion(
                found: document.schemaVersion, supported: BoardDocument.currentSchemaVersion)
        }
        let pages = document.pages ?? []
        guard (0..<max(1, pages.count)).contains(document.activePageIndex ?? 0) else {
            throw Failure.invalidPage
        }
        guard Set(pages.map(\.id)).count == pages.count else { throw Failure.duplicatePage }
        try validate(nodes: document.board.nodes, edges: document.board.edges, groups: document.board.groups)
        for page in pages {
            try validate(nodes: page.nodes, edges: page.edges, groups: page.groups)
        }
    }

    static func validate(nodes: [DiagramNode], edges: [DiagramEdge], groups: [DiagramGroup]) throws {
        let ids = Set(nodes.map(\.id))
        guard ids.count == nodes.count else { throw Failure.duplicateNode }
        for node in nodes {
            guard node.x.isFinite, node.y.isFinite, node.width > 0, node.height > 0,
                  (node.x + node.width).isFinite, (node.y + node.height).isFinite else {
                throw Failure.invalidGeometry
            }
            guard Set(node.metadata.map(\.id)).count == node.metadata.count else { throw Failure.duplicateField }
        }
        guard Set(edges.map(\.id)).count == edges.count else { throw Failure.duplicateEdge }
        for edge in edges {
            guard ids.contains(edge.sourceNodeID), ids.contains(edge.targetNodeID) else {
                throw Failure.invalidEndpoint
            }
            if let route = edge.manualRoute, !route.waypoints.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
                throw Failure.invalidRoute
            }
        }
        guard Set(groups.map(\.id)).count == groups.count else { throw Failure.duplicateGroup }
        for group in groups {
            guard group.nodeIDs.count >= 2, group.nodeIDs.isSubset(of: ids) else { throw Failure.invalidGroup }
        }
    }
}
