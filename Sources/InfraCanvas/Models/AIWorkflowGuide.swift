import AppKit
import Foundation

enum AIWorkflowGuide {
    static let wikiURL = URL(string: "https://github.com/RamenPacket84/InfraCanvas/wiki")!
    static let aiWikiPageURL = URL(string: "https://github.com/RamenPacket84/InfraCanvas/wiki/Home#using-ai-with-infracanvas")!
    static let repositoryURL = URL(string: "https://github.com/RamenPacket84/InfraCanvas")!

    struct ExamplePrompt: Identifiable, Equatable {
        var id: String
        var title: String
        var subtitle: String
        var prompt: String
    }

    static let examplePrompts: [ExamplePrompt] = [
        ExamplePrompt(
            id: "cloud-webapp",
            title: "Multi-Tier Cloud Architecture",
            subtitle: "CDN, load balancer, API tier, worker queue, and databases",
            prompt: "Build a clean .infracanvas board for a production cloud web app with Clients, Edge CDN/WAF, Load Balancer, API Service, Background Worker, Redis Cache, and Primary/Replica Postgres inside VPC and Private Data Subnet zones."
        ),
        ExamplePrompt(
            id: "office-network",
            title: "Office & Homelab Network",
            subtitle: "Firewall, core PoE switch, Wi-Fi AP, and Storage NAS",
            prompt: "Build an uncluttered .infracanvas network topology showing ISP Fiber WAN, Edge Firewall, Core PoE Switch, Wi-Fi Access Point, and a Storage NAS inside a Trusted LAN zone with typed Ethernet, Fiber, and PoE connectors."
        ),
        ExamplePrompt(
            id: "incident-flow",
            title: "Incident Response Runbook",
            subtitle: "Alert triage, severity decision diamond, and escalation paths",
            prompt: "Build a clean .infracanvas flowchart for an on-call incident response process: Alert Triggered, Automated Triage, SEV-1 decision diamond, War Room escalation vs Standard Fix, and Postmortem completion."
        )
    ]

    /// Self-contained prompt + schema specification that lets any AI assistant generate
    /// valid, well-proportioned `.infracanvas` JSON boards without needing the source repo.
    static var starterPrompt: String {
        let shapes = NodeShape.allCases.map(\.rawValue).joined(separator: " | ")
        let fillStyles = NodeFillStyle.allCases.map(\.rawValue).joined(separator: " | ")
        let borderStyles = NodeBorderStyle.allCases.map(\.rawValue).joined(separator: " | ")
        let tints = NodeTint.allCases.map(\.rawValue).joined(separator: " | ")
        let categories = ComponentCategory.allCases.map(\.rawValue).joined(separator: " | ")
        let connectorStyles = ConnectorStyle.allCases.map(\.rawValue).joined(separator: " | ")
        let connectorKinds = ConnectorKind.allCases.map(\.rawValue).joined(separator: " | ")
        let arrows = ConnectorArrowStyle.allCases.map(\.rawValue).joined(separator: " | ")
        let sides = ConnectorAnchorSide.allCases.map(\.rawValue).joined(separator: " | ")

        return """
        You are helping me create or edit a diagram for InfraCanvas (a native macOS diagramming app).
        Output a valid `.infracanvas` JSON file (UTF-8, pretty-printed) that conforms to InfraCanvas schemaVersion \(BoardDocument.currentSchemaVersion).

        ## Document Structure
        Top-level JSON object:
        {
          "schemaVersion": \(BoardDocument.currentSchemaVersion),
          "activePageIndex": 0,
          "board": { <same fields as the active page, with "name" set to the document title> },
          "pages": [
            {
              "id": "<RFC 4122 UUID>",
              "name": "<Page name>",
              "backgroundStyle": "grid" | "solid",
              "lineJumpsEnabled": true,
              "groups": [],
              "nodes": [ ... ],
              "edges": [ ... ]
            }
          ]
        }

        ## Node Fields
        Each item in `nodes`:
        - `id`: unique uppercase RFC 4122 UUID string
        - `title`: short label (keep concise so it does not truncate)
        - `subtitle`: short secondary line
        - `notes`: optional detailed description shown in the Inspector
        - `symbolName`: valid macOS 14+ SF Symbol name (e.g. `macbook`, `cloud`, `network`, `wifi`, `lock.shield`, `checkmark.seal`, `server.rack`, `cylinder.split.1x2`, `person.3`, `globe`, `switch.2`, `gearshape.2`, `textformat`)
        - `x`, `y`, `width`, `height`: numbers on a 32pt grid
        - `tint`: \(tints)
        - `category`: \(categories)
        - `shape`: \(shapes)
        - `fillStyle`: \(fillStyles)
        - `borderStyle`: \(borderStyles)
        - `hasShadow`: true for foreground cards/pills, false for containers/text
        - `isLocked`: false, `isHidden`: false
        - `metadata`: array of `{ "id": "<UUID>", "key": "<Label>", "value": "<Value>" }`

        ## Edge Fields
        Each item in `edges`:
        - `id`: unique uppercase RFC 4122 UUID string
        - `sourceNodeID`, `targetNodeID`: matching node UUIDs
        - `label`: short connector label, `showsLabel`: true
        - `hasArrow`: true, `startArrow`: \(arrows), `endArrow`: \(arrows)
        - `style`: \(connectorStyles)
        - `kind`: \(connectorKinds)
        - `manualRoute` (optional, for orthogonal elbows):
          `{ "sourceSide": "\(sides)", "targetSide": "\(sides)", "waypoints": [{ "x": 0, "y": 0 }] }`

        ## Layout & Visual Quality Rules (Important!)
        1. **Coordinate system is Y-up**: larger `y` is higher on screen (`y: 700` is near the top, `y: 128` is near the bottom).
        2. **Avoid text truncation**: use `width: 240` to `264` and `height: 96` for standard `roundedCard` nodes (`fillStyle: "accentBar"`), and keep titles/subtitles concise.
        3. **Zones / Containers**: use `shape: "container"`, `fillStyle: "tinted"`, `borderStyle: "dashed"`. Reserve ~64pt at the top inside a container for its header bar + subtitle (e.g. container `height: 224` with child cards at `container.y + 32`, `height: 96`).
        4. **Keep it uncluttered**: leave at least 128–192pt between neighboring cards so connector labels sit in open whitespace without overlapping boxes or headers.
        5. **Prevent overlapping lines**: when multiple connectors attach to the same node, use `manualRoute` with distinct `sourceSide` / `targetSide` anchors (`top`, `right`, `bottom`, `left`) and clean right-angle `waypoints`.
        6. **Match `board` and `pages[0]`**: keep `board.nodes`, `board.edges`, and `board.groups` identical to `pages[activePageIndex]`.

        ## My Diagram Request
        [Describe the architecture, network, or workflow you want InfraCanvas to build here.]
        """
    }

    static var mermaidStarterPrompt: String {
        """
        Generate a clean Mermaid flowchart (`flowchart LR` or `flowchart TD`) for my diagram so I can paste it into InfraCanvas via File -> Import -> Mermaid…
        Keep node labels concise, group related components in `subgraph` blocks, and label every edge clearly.

        My diagram request:
        [Describe your architecture, network, or workflow here.]
        """
    }

    @MainActor
    static func copyToPasteboard(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }
}
