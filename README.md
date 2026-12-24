# InfraCanvas

InfraCanvas is a native, local-first macOS diagramming app for mapping cloud architectures, network topologies, workflows, and connected ideas—without subscriptions, cloud accounts, or lock-in.

[Website](https://infra-canvas.com) · [Wiki](https://github.com/RamenPacket84/InfraCanvas/wiki) · [Screenshots](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#screenshots) · [Using AI](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#using-ai-with-infracanvas) · [Releases](https://github.com/RamenPacket84/InfraCanvas/releases)

![InfraCanvas Cloud Web Architecture](site/assets/cloud-web-architecture.png)

## Highlights

- **Native & Local-First**: Built in Swift and SwiftUI for macOS 14+, storing boards as portable, Git-friendly JSON `.infracanvas` files.
- **220+ Components & Visual Primitives**: Searchable catalog, 8 shapes (cards, rectangles, pills, diamonds, cylinders, callouts, text labels, and persistent VPC/subnet zones), framed groups, and Shape Data metadata.
- **Smart Connectors**: Straight, curved Bezier, and obstacle-aware rounded-elbow connectors with line jumps, custom arrowheads, typed links (`Ethernet`, `Wi-Fi`, `Fiber`, `VPN`, `Power`, `Dependency`), and manual bend points.
- **Direct Canvas Editing**: Drag-and-drop placement, hover connection ports, inline editing, 8 resize handles, smart alignment guides, hierarchical auto-layout, multi-page boards, Outline sidebar, Find on Canvas (`⌘F`), and an interactive minimap.
- **Export & Interop**: Export boards or selections to **PNG**, **PDF**, or **SVG** (Light, Dark, Solid, Grid, or Transparent), copy directly to clipboard, and import/export **Mermaid** flowcharts.
- **Bring Your Own AI**: Built-in **Help → Using AI with InfraCanvas…** guide and one-click schema starter prompt so you can generate or refine `.infracanvas` boards with any AI assistant—no API keys required.

## Import a Terraform configuration

1. Choose **File → Import → Terraform Configuration…**. Select a folder for a complete project or one `.tf` file to exclude its siblings. Click **Review**.
2. Check the resource counts, preview and warnings. **Architecture View** groups services by VPC and subnet and shows forwarding and association links. **Dependency View** uses dashed arrows pointing from consumers to their prerequisites, including explicit ordering.
3. Choose **New Document** for a separate unsaved diagram, **New Page in Current Document** for a uniquely named page, or **Current Board** to place a copy beside your existing diagram. Click **Import**. You can edit the shapes, connectors and Shape Data immediately. Use **⌘Z** to undo an import.
4. Choose **File → Save** to keep the diagram. Reimporting adds a fresh copy. Changes to Terraform files do not update saved boards.

**Try the sample.** From the repository, select [Tests/InfraCanvasTests/Fixtures/ThreeTier](Tests/InfraCanvasTests/Fixtures/ThreeTier) in step 1. The two files define 23 resources. The default architecture diagram has seven components, seven zones and ten connections. The required AMI variable has no default. You can import the example without providing one. [Review the sample diagram](Docs/Samples/ThreeTier.png).

**Advanced Options** control automatic arrangement, VPC and subnet boundaries, security groups, IAM, data sources, supporting resources, subtitles and architecture associations. Supporting records such as listeners may contribute connections without appearing as separate shapes. The preview updates without rereading your files. Large diagrams show counts without a thumbnail.

**Coverage and limits.** The importer reads visible `.tf` files directly in the selected folder and follows accessible local module calls within the project. It supports [49 AWS resource mappings](Docs/TerraformImport.md#mapping-and-display), including networking, EC2, load balancing, Lambda, ECS, EKS, RDS, storage, messaging and security. Unmapped types use generic editable components. Missing variables, remote or inaccessible modules, unsupported expressions and unresolved repetition can produce an incomplete diagram. If a condition is unknown, Architecture View omits uncertain links and placement. Dependency View can show references from both branches. Expand the warnings before importing. Network permissions alone do not establish traffic.

**Privacy.** Processing stays on your Mac. InfraCanvas does not install or run Terraform, run project commands, contact providers, download modules, or read state or `.tfvars` files. It uses selected display values and Shape Data, including identifiers, source locations and network details. Mark sensitive variables in Terraform and review labels before sharing diagrams. Unmarked secrets in ordinary names cannot always be recognized.

## Download

Download the latest Developer ID signed and Apple-notarized release from [GitHub Releases](https://github.com/RamenPacket84/InfraCanvas/releases/latest) (requires **macOS 14.0 or later**).

1. Download the latest `.dmg` file.
2. Open the disk image.
3. Drag **InfraCanvas** into your **Applications** folder.

## Documentation

Full guides, shortcuts, and screenshots live in the [InfraCanvas Wiki](https://github.com/RamenPacket84/InfraCanvas/wiki):

- [Getting Started](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#getting-started) — installation, quick start, and connector styles
- [Canvas Tips](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#canvas-tips) & [Keyboard Shortcuts](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#keyboard-shortcuts)
- [Using AI with InfraCanvas](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#using-ai-with-infracanvas) — CLI agents, web chat, Mermaid import, and schema starter prompt
- [Screenshots](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#screenshots) · [Releases](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#releases) · [Troubleshooting](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#troubleshooting) · [Roadmap](https://github.com/RamenPacket84/InfraCanvas/wiki/Home#roadmap)

## Building from Source

```bash
swift build
swift test
```

You can also open `InfraCanvas.xcodeproj` in Xcode to build and run the macOS app bundle.

## License

InfraCanvas is open source under the [MIT License](LICENSE).
