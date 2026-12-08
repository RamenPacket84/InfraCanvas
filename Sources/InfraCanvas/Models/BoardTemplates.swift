import Foundation

struct BoardTemplate: Identifiable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var symbolName: String
    var tint: NodeTint
    var makePages: @Sendable () -> [BoardPage]
}

enum BoardTemplates {
    static let all: [BoardTemplate] = [
        BoardTemplate(
            id: "blank",
            title: "Blank Board",
            subtitle: "Start with an empty infinite canvas",
            symbolName: "square.dashed",
            tint: .gray,
            makePages: {
                [BoardPage(name: "Page 1")]
            }
        ),
        BoardTemplate(
            id: "cloud-web",
            title: "Cloud Web Architecture",
            subtitle: "VPC zones, edge CDN, API tier, Redis cache, and primary/replica databases",
            symbolName: "cloud",
            tint: .blue,
            makePages: { [makeCloudArchitecturePage(), makeCloudObservabilityPage()] }
        ),
        BoardTemplate(
            id: "network-topology",
            title: "Office & Homelab Network",
            subtitle: "Firewall, core router, managed switch, Wi-Fi AP, and typed Ethernet/Wi-Fi/VPN links",
            symbolName: "network",
            tint: .green,
            makePages: { [makeNetworkTopologyPage()] }
        ),
        BoardTemplate(
            id: "incident-workflow",
            title: "Incident Response Flow",
            subtitle: "Start/end pills, severity decision diamond, runbook callout, and escalation paths",
            symbolName: "flowchart",
            tint: .orange,
            makePages: { [makeIncidentWorkflowPage()] }
        ),
        BoardTemplate(
            id: "solution-map",
            title: "Solution Architecture Map",
            subtitle: "End-to-end grouped system map from stakeholders and controls to delivery",
            symbolName: "square.3.layers.3d",
            tint: .purple,
            makePages: {
                [BoardPage(from: .starterSolutionMap, pageName: "Solution Map")]
            }
        )
    ]

    private static func makeCloudArchitecturePage() -> BoardPage {
        let vpc = DiagramNode(
            title: "Production VPC (10.0.0.0/16)",
            subtitle: "us-east-1 • Multi-AZ",
            symbolName: "cloud",
            x: 320,
            y: 40,
            width: 820,
            height: 460,
            tint: .blue,
            category: .cloud,
            shape: .container,
            fillStyle: .tinted,
            borderStyle: .dashed
        )
        let dataSubnet = DiagramNode(
            title: "Private Data Subnet",
            subtitle: "No public ingress",
            symbolName: "lock.shield",
            x: 840,
            y: 72,
            width: 268,
            height: 356,
            tint: .orange,
            category: .network,
            shape: .container,
            fillStyle: .tinted,
            borderStyle: .dashed
        )
        let users = DiagramNode(
            title: "Clients & Browsers",
            subtitle: "Web & mobile traffic",
            symbolName: "person.3",
            x: 40,
            y: 230,
            width: 190,
            height: 92,
            tint: .purple,
            category: .people,
            shape: .pill,
            fillStyle: .tinted,
            hasShadow: true
        )
        let edgeLB = DiagramNode(
            title: "Edge Load Balancer",
            subtitle: "TLS termination & WAF",
            symbolName: "arrow.triangle.branch",
            x: 360,
            y: 230,
            width: 196,
            height: 92,
            tint: .green,
            category: .network,
            shape: .roundedCard,
            fillStyle: .accentBar,
            hasShadow: true,
            metadata: [NodeMetadataField(key: "Port", value: "443 / HTTPS")]
        )
        let api = DiagramNode(
            title: "API Service Cluster",
            subtitle: "Auto-scaled containers",
            symbolName: "curlybraces.square",
            x: 612,
            y: 296,
            width: 196,
            height: 92,
            tint: .blue,
            category: .service,
            shape: .roundedCard,
            fillStyle: .accentBar,
            hasShadow: true
        )
        let worker = DiagramNode(
            title: "Async Worker",
            subtitle: "Background jobs & webhooks",
            symbolName: "gearshape.2",
            x: 612,
            y: 140,
            width: 196,
            height: 92,
            tint: .blue,
            category: .service,
            shape: .roundedCard,
            fillStyle: .accentBar,
            hasShadow: true
        )
        let primaryDB = DiagramNode(
            title: "Primary Postgres",
            subtitle: "Transactional store",
            symbolName: "cylinder.split.1x2",
            x: 880,
            y: 284,
            width: 190,
            height: 96,
            tint: .orange,
            category: .data,
            shape: .cylinder,
            fillStyle: .tinted,
            hasShadow: true
        )
        let cache = DiagramNode(
            title: "Redis Cache",
            subtitle: "Sessions & rate limits",
            symbolName: "memorychip",
            x: 880,
            y: 120,
            width: 190,
            height: 92,
            tint: .orange,
            category: .data,
            shape: .roundedCard,
            fillStyle: .accentBar,
            hasShadow: true
        )

        return BoardPage(
            name: "Cloud Architecture",
            nodes: [vpc, dataSubnet, users, edgeLB, api, worker, primaryDB, cache],
            edges: [
                DiagramEdge(sourceNodeID: users.id, targetNodeID: edgeLB.id, label: "HTTPS", style: .orthogonal, kind: .ethernet),
                DiagramEdge(sourceNodeID: edgeLB.id, targetNodeID: api.id, label: "routes", style: .orthogonal, kind: .ethernet),
                DiagramEdge(sourceNodeID: api.id, targetNodeID: primaryDB.id, label: "reads / writes", style: .orthogonal, kind: .generic),
                DiagramEdge(sourceNodeID: api.id, targetNodeID: cache.id, label: "caches", style: .curved, kind: .dependency),
                DiagramEdge(sourceNodeID: api.id, targetNodeID: worker.id, label: "enqueues", style: .orthogonal, kind: .dependency),
                DiagramEdge(sourceNodeID: worker.id, targetNodeID: primaryDB.id, label: "updates", style: .curved, kind: .generic)
            ]
        )
    }

    private static func makeCloudObservabilityPage() -> BoardPage {
        let title = DiagramNode(
            title: "Observability & Incident Pipeline",
            subtitle: "Telemetry, alerts, and on-call routing",
            symbolName: "textformat",
            x: 60,
            y: 340,
            width: 340,
            height: 72,
            tint: .gray,
            category: .general,
            shape: .text,
            fillStyle: .none,
            borderStyle: .none
        )
        let logs = DiagramNode(title: "Log Stream", subtitle: "Structured JSON logs", symbolName: "list.bullet.rectangle", x: 60, y: 180, width: 190, height: 92, tint: .orange, category: .data, fillStyle: .accentBar)
        let monitor = DiagramNode(title: "Monitoring", subtitle: "Metrics & SLO burn", symbolName: "waveform.path.ecg", x: 340, y: 180, width: 190, height: 92, tint: .orange, category: .service, fillStyle: .accentBar)
        let onCall = DiagramNode(title: "On-Call Team", subtitle: "Pager & Slack triage", symbolName: "person.3", x: 620, y: 180, width: 190, height: 92, tint: .purple, category: .people, fillStyle: .accentBar)

        return BoardPage(
            name: "Observability",
            nodes: [title, logs, monitor, onCall],
            edges: [
                DiagramEdge(sourceNodeID: logs.id, targetNodeID: monitor.id, label: "ingests", style: .orthogonal),
                DiagramEdge(sourceNodeID: monitor.id, targetNodeID: onCall.id, label: "alerts", style: .orthogonal, kind: .fiber)
            ]
        )
    }

    private static func makeNetworkTopologyPage() -> BoardPage {
        let lanZone = DiagramNode(
            title: "Trusted LAN (192.168.10.0/24)",
            subtitle: "VLAN 10 • Workstations & Storage",
            symbolName: "network",
            x: 420,
            y: 40,
            width: 620,
            height: 360,
            tint: .green,
            category: .network,
            shape: .container,
            fillStyle: .tinted,
            borderStyle: .dashed
        )
        let internet = DiagramNode(title: "ISP / Internet", subtitle: "1 Gbps Fiber WAN", symbolName: "globe", x: 40, y: 200, width: 180, height: 92, tint: .blue, category: .network, shape: .pill, fillStyle: .tinted)
        let firewall = DiagramNode(title: "Edge Firewall", subtitle: "WireGuard VPN & NAT", symbolName: "shield.lefthalf.filled", x: 260, y: 200, width: 180, height: 92, tint: .red, category: .network, fillStyle: .accentBar)
        let coreSwitch = DiagramNode(title: "Core PoE Switch", subtitle: "2.5G Managed L2/L3", symbolName: "switch.2", x: 480, y: 200, width: 190, height: 92, tint: .green, category: .network, fillStyle: .accentBar)
        let wifiAP = DiagramNode(title: "Wi-Fi 6E AP", subtitle: "PoE+ ceiling access point", symbolName: "wifi", x: 760, y: 270, width: 190, height: 92, tint: .green, category: .network, fillStyle: .accentBar)
        let nas = DiagramNode(title: "Storage NAS", subtitle: "RAIDZ2 backups & media", symbolName: "externaldrive", x: 760, y: 90, width: 190, height: 96, tint: .orange, category: .data, shape: .cylinder, fillStyle: .tinted)

        return BoardPage(
            name: "Network Topology",
            nodes: [lanZone, internet, firewall, coreSwitch, wifiAP, nas],
            edges: [
                DiagramEdge(sourceNodeID: internet.id, targetNodeID: firewall.id, label: "Fiber WAN", style: .orthogonal, kind: .fiber),
                DiagramEdge(sourceNodeID: firewall.id, targetNodeID: coreSwitch.id, label: "10G Uplink", style: .orthogonal, kind: .ethernet),
                DiagramEdge(sourceNodeID: coreSwitch.id, targetNodeID: wifiAP.id, label: "PoE+ 2.5G", style: .orthogonal, kind: .power),
                DiagramEdge(sourceNodeID: coreSwitch.id, targetNodeID: nas.id, label: "10G Trunk", style: .orthogonal, kind: .ethernet)
            ]
        )
    }

    private static func makeIncidentWorkflowPage() -> BoardPage {
        let start = DiagramNode(title: "Alert Triggered", subtitle: "Monitor or customer report", symbolName: "play.circle", x: 60, y: 220, width: 180, height: 84, tint: .green, category: .process, shape: .pill, fillStyle: .tinted)
        let decision = DiagramNode(title: "SEV-1 / Outage?", subtitle: "Customer impact check", symbolName: "diamond", x: 310, y: 206, width: 196, height: 112, tint: .orange, category: .process, shape: .diamond, fillStyle: .tinted)
        let escalate = DiagramNode(title: "Open War Room", subtitle: "Page Incident Commander", symbolName: "exclamationmark.octagon", x: 580, y: 310, width: 196, height: 92, tint: .red, category: .security, fillStyle: .accentBar)
        let standardFix = DiagramNode(title: "Standard Triage", subtitle: "Assign ticket to service team", symbolName: "wrench.and.screwdriver", x: 580, y: 120, width: 196, height: 92, tint: .blue, category: .process, fillStyle: .accentBar)
        let resolved = DiagramNode(title: "Resolved & Postmortem", subtitle: "Document root cause", symbolName: "stop.circle", x: 860, y: 220, width: 196, height: 84, tint: .green, category: .process, shape: .pill, fillStyle: .tinted)
        let note = DiagramNode(title: "SLA Reminder", subtitle: "Update status page every 15m", notes: "Verify rollback checklist before deploying hotfixes.", symbolName: "note.text", x: 580, y: 440, width: 220, height: 128, tint: .orange, category: .general, shape: .callout, fillStyle: .tinted)

        return BoardPage(
            name: "Incident Response",
            nodes: [start, decision, escalate, standardFix, resolved, note],
            edges: [
                DiagramEdge(sourceNodeID: start.id, targetNodeID: decision.id, label: "triage", style: .orthogonal),
                DiagramEdge(sourceNodeID: decision.id, targetNodeID: escalate.id, label: "Yes — SEV-1", style: .orthogonal, kind: .fiber),
                DiagramEdge(sourceNodeID: decision.id, targetNodeID: standardFix.id, label: "No — SEV-2/3", style: .orthogonal, kind: .dependency),
                DiagramEdge(sourceNodeID: escalate.id, targetNodeID: resolved.id, label: "mitigated", style: .orthogonal),
                DiagramEdge(sourceNodeID: standardFix.id, targetNodeID: resolved.id, label: "fixed", style: .orthogonal)
            ]
        )
    }
}
