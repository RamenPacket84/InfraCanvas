# InfraCanvas

InfraCanvas is a native, local-first macOS diagramming app for mapping cloud architectures, network topologies, workflows, and connected ideas.

[Website](https://infra-canvas.com) · [Wiki](https://github.com/RamenPacket84/InfraCanvas/wiki) · [Screenshots](https://github.com/RamenPacket84/InfraCanvas/wiki/Screenshots) · [Releases](https://github.com/RamenPacket84/InfraCanvas/releases)

## Download

Download the latest Developer ID signed and Apple-notarized release from [GitHub Releases](https://github.com/RamenPacket84/InfraCanvas/releases/latest).

InfraCanvas requires macOS 14.0 or later.

To install it:

1. Download the latest `.dmg` file.
2. Open the disk image.
3. Drag InfraCanvas to the Applications folder.

## Features

- Searchable component catalog with 220+ templates plus a board Outline sidebar with lock/hide controls and Shape Data metadata fields.
- Rich visual primitives: cards, rectangles, pills, decision diamonds, database cylinders, callouts, borderless text labels, and persistent VPC/subnet containers & framed groups.
- Multi-page `.infracanvas` documents, starter template gallery, and Find on Canvas (`Command-F`).
- Straight, curved Bezier, and obstacle-aware rounded-elbow connectors with line jumps, custom start/end arrowheads, wrapped labels, typed link styles, and manual bend points.
- Infinite canvas with drag-and-drop from catalog, double-click inline editing, 8 resize handles, hover connection ports, smart alignment guides, hierarchical auto-layout, and an interactive minimap navigator.
- Save and open `.infracanvas` board files; import and export Mermaid flowcharts.
- Export boards or selections as PNG, PDF, or SVG (with Light, Dark, Solid, Grid, or Transparent background options), or copy directly as PNG, SVG, or Mermaid.
- Undo and redo for editing, layout, connectors, grouping, and deletion.
- Dot-grid or solid canvas backgrounds.

## Quick Start

1. Start from a blank board or choose **File → New from Template…** (`Shift-Command-T`) for a starter architecture, network, or incident response diagram.
2. Drag components from the left catalog onto the canvas (or click to place them) and resize from any of the 8 corner or edge handles.
3. Hover over a component and drag from an outer connection port to wire directly to another component—or press `C` to use the **Connect** tool.
4. Double-click any title, subtitle, or connector label to edit inline, or select components and connectors to customize shapes, fills, symbols, arrowheads, and Shape Data in the Inspector.
5. Save your multi-page board with **File → Save** (`Command-S`), or export to PNG, PDF, SVG, or Mermaid.

To add a connector bend, right-click an elbow connector and choose **Add Bend Here**. Drag the bend handle to reposition it, or choose **Reset to Automatic Route** to return to automatic routing.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Command-N` | New board |
| `Shift-Command-T` | New from template |
| `Command-O` | Open a board |
| `Command-F` | Find on canvas |
| `Command-S` | Save |
| `Shift-Command-S` | Save As |
| `Command-E` | Export as PNG |
| `Shift-Command-E` | Export as PDF |
| `Option-Command-E` | Export as SVG |
| `Command-C` / `Command-X` / `Command-V` | Copy / cut / paste |
| `Shift-Command-C` | Copy board or selection as PNG |
| `Command-A` | Select all components |
| `Command-D` | Duplicate selection |
| `Command-Z` / `Shift-Command-Z` | Undo / redo |
| `Command-L` | Connect two selected components |
| `Shift-Command-N` | Add a component |
| `Command-+` / `Command--` | Zoom in / out |
| `Command-0` | Reset the view |
| `Command-1` | Zoom to fit all components |
| `Command-2` | Zoom to selection |
| `Command-'` | Toggle snap to grid |
| `Escape` | Cancel connection / return to Select / clear selection |
| `V` / `H` / `C` | Switch to Select / Pan / Connect tool |
| `Space` (hold) | Temporarily pan the canvas |
| `Arrow Keys` | Nudge selection |
| `Shift-Arrow Keys` | Nudge by one grid step |
| `Command-G` / `Shift-Command-G` | Group / ungroup selection |
| `Command-]` / `Command-[` | Bring forward / send backward |
| `Shift-Command-]` / `Shift-Command-[` | Bring to front / send to back |
| `Delete` | Delete the selection |

## Canvas Tips

- Drag components directly from the catalog onto the canvas, or click to place them.
- Double-click a component title, subtitle, or connector label to edit it inline.
- Hover over a component and drag from any outer connection port to wire directly to another component.
- Drag empty canvas space to marquee-select components (hold `Shift` to add to the current selection).
- Pan using two-finger trackpad scroll, holding `Space` while dragging, middle-mouse dragging, the Pan tool (`H`), or clicking/dragging the minimap.
- Use the scroll wheel to zoom. On a trackpad, hold `Option` while scrolling to zoom instead of pan.
- Resize from any of the 8 corner or edge handles; hold `Shift` on a corner handle to preserve proportions.
- Hold `Option` while dragging or resizing to bypass snap-to-grid and smart alignment guides for that gesture.
- Use the toolbar or Canvas menu to switch between dot-grid and solid backgrounds, or toggle connector line jumps in the Board Inspector.
- Select a connector to edit its label, start/end arrowheads, visibility, link type, and Straight/Curved/Elbow routing style.
- Right-click components, connectors, groups, or empty canvas space for additional actions (including Bulk Style, Align/Distribute, Lock/Hide, and Copy as PNG/SVG).

## File Format

Boards are saved as portable, Git-friendly JSON `.infracanvas` files (supporting multiple pages, zones, styles, and Shape Data metadata) and can be shared with other InfraCanvas users. You can also import and export Mermaid flowcharts from the **File** and **Edit** menus.

## License

InfraCanvas is open source under the [MIT License](LICENSE).
