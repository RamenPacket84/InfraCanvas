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
