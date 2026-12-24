# Changelog

All notable changes to InfraCanvas will be documented here.

## 0.4.0 - 2026-12-24

- Import a local Terraform project or a single `.tf` file as an editable diagram. Preview AWS architecture or Terraform dependencies, review warnings and choose a new document, a new page or the current board.
- Group resources by VPC and subnet, align Availability Zones and distinguish confirmed forwarding from possible dependencies. Import runs offline without Terraform or cloud credentials.
- Find both Terraform and Mermaid under **File → Import**.
- Improved routing performance on dense diagrams and preserved board settings when exporting a selection. Oversized PNG exports now offer safer alternatives.
- Strengthened document validation, clipboard handling, undo history and page management.
- Updated the macOS app to version `0.4.0` (build 8).

## 0.3.1 - 2026-12-24

- **In-App AI Workflow Guide (`Help → Using AI with InfraCanvas…`)**: Added a native Help tutorial covering both AI CLI/coding agents and Web/Desktop AI chat + Mermaid import workflows, with example prompts and direct links to the GitHub Wiki.
- **One-Click AI Starter Prompt (`Help → Copy AI Starter Prompt`)**: Copies a self-contained, schema-synced `.infracanvas` v8 prompt and layout guide so any AI assistant can generate clean, uncluttered boards without API keys or cloning the repository.
- Updated the macOS app to version `0.3.1` (build 7).

## 0.3.0 - 2026-12-08

- **Visual Primitives & Zones**: Added 8 node shapes (Card, Rectangle, Pill, Diamond, Cylinder, Callout, Text Label, and Zone/Container), accent bars, solid/tinted/plain fill styles, border styles, optional shadows, persistent framed groups, and a searchable SF Symbol picker.
- **Direct Canvas Interaction**: Added 8 corner/edge resize handles with directional cursors, hover connection ports with live wire previews, drag-and-drop from the catalog, double-click inline text editing, smart alignment guides, marquee-select by default (`V`/`H`/`C` tool keys, `Space` and middle-mouse pan), subtle dot grid background, and an interactive minimap.
- **Smart Routing & Connectors**: Added curved Bezier connectors, rounded elbow corners, semicircular line jumps across crossings, customizable start/end arrowheads, parallel edge separation, wrapped connector labels, and world-space route caching for smoother panning and zooming.
- **Multi-Page Boards, Outline & Templates**: Added multi-page `.infracanvas` documents (schema v8), a starter Template Gallery (`Shift-Command-T`), an Outline sidebar with Lock/Hide controls, Shape Data key-value metadata, hierarchical Auto-Layout, and Find on Canvas (`Command-F`).
- **Export & Interoperability**: Added vector SVG export (`Option-Command-E`), Light/Dark/Transparent/Grid export options, selection-only export, clipboard copy as PNG (`Shift-Command-C`) or SVG, and Mermaid flowchart import/export.
- **Inspector & Polish**: Added bulk styling, Match Width/Height, exact coordinate/size editing, color swatches, native document edited indicators, safe text-field shortcut handling, and synced the bundled app icon resource.
- Updated the macOS app to version `0.3.0` (build 6).

## 0.2.2 - 2026-11-22

- Updated the app icon to match the CRT style of ShellRef and Terminal Atlas.
- Gave each window its own board and kept document commands focused on the active window.
- Grouped continuous Inspector typing into single undo actions.
- Corrected the Up and Down arrow key directions on the canvas.

## 0.2.1 - 2026-08-23

- Fixed undo and redo dirty-state tracking relative to the last saved board.
- Made Save As keep the current document unchanged when writing fails.
- Rejected board files created by newer, unsupported document schemas.
- Improved elbow connector routing around dense obstacle layouts.
- Added regression coverage for persistence, schema compatibility, and routing.
- Updated the macOS app to build 3.

## 0.2.0 - 2026-07-11

- Added manual bend points for elbow connectors.
- Added draggable connector bend handles with snap-to-grid support.
- Added connector actions for adding, removing, and resetting manual bends.
- Preserved manual connector routes through save/load, copy, duplicate, undo, and export.

## 0.1.0 - 2026-07-03

- Initial open-source release preparation.
- Native macOS canvas for mapping infrastructure, systems, and connected ideas.
- Component catalog, connect tool, elbow routing, labels, grouping, export, and typed connectors.
