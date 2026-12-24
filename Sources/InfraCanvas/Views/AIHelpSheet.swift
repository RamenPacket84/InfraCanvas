import AppKit
import SwiftUI

struct AIHelpSheet: View {
    @EnvironmentObject private var boardStore: BoardStore
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case cliAgents = "AI CLI & Agents"
        case webChat = "Web Chat & Mermaid"
        case prompt = "Starter Prompt"

        var id: String { rawValue }
    }

    @State private var selectedTab: Tab = .cliAgents
    @State private var copiedFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            Picker("Tutorial Section", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .cliAgents:
                        cliAgentsContent
                    case .webChat:
                        webChatContent
                    case .prompt:
                        starterPromptContent
                    }
                }
                .padding(.vertical, 2)
            }

            Divider()

            footer
        }
        .padding(20)
        .frame(width: 640, height: 540)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            SafeSymbolImage(name: "sparkles")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.blue)
                .frame(width: 40, height: 40)
                .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                Text("Using AI with InfraCanvas")
                    .font(.title2.weight(.semibold))
                Text("Bring your own AI assistant — no API keys or cloud accounts required in InfraCanvas. Boards are plain JSON `.infracanvas` files that any AI can create or refine.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)
        }
    }

    private var cliAgentsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            infoBanner(
                symbol: "terminal",
                tint: .blue,
                title: "Best for Claude Code, Gemini CLI, Codex, Antigravity, or Cursor",
                message: "AI coding agents can write `.infracanvas` files directly to disk and open them straight in InfraCanvas."
            )

            stepCard(
                number: 1,
                title: "Copy the AI Starter Prompt",
                detail: "Click \"Copy Starter Prompt\" below. It teaches your AI the exact InfraCanvas schema (v\(BoardDocument.currentSchemaVersion)), Y-up layout rules, card sizing, and connector anchor tips so boards come out clean on the first try."
            )

            stepCard(
                number: 2,
                title: "Paste into your AI agent and describe your board",
                detail: "Open your preferred AI CLI or coding assistant in the folder where you want to save boards, paste the starter prompt, and replace the final section with what you want built (components, zones, key flows, or layout preferences like \"don't make it too crowded\")."
            )

            stepCard(
                number: 3,
                title: "Open and refine directly in InfraCanvas",
                detail: "Ask the agent to save the file with a `.infracanvas` extension (for example, `my-architecture.infracanvas`). Double-click the file—or choose File → Open… (⌘O)—to inspect, drag, tweak, and export it as PNG, PDF, or SVG."
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("Example Prompts to Try")
                    .font(.headline)

                ForEach(AIWorkflowGuide.examplePrompts) { example in
                    examplePromptRow(example)
                }
            }
            .padding(.top, 2)
        }
    }

    private var webChatContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            infoBanner(
                symbol: "bubble.left.and.bubble.right",
                tint: .purple,
                title: "No Terminal needed — works with ChatGPT, Claude, Gemini, and more",
                message: "Use either the full `.infracanvas` JSON prompt for zones, icons, and Shape Data—or Mermaid for fast one-paste flowcharts."
            )

            VStack(alignment: .leading, spacing: 10) {
                Text("Option A: Full `.infracanvas` Board (Recommended)")
                    .font(.headline)

                stepCard(
                    number: 1,
                    title: "Paste the Starter Prompt into your AI chat",
                    detail: "Click \"Copy Starter Prompt\" below, paste it into ChatGPT, Claude, or Gemini, and describe your diagram at the bottom."
                )

                stepCard(
                    number: 2,
                    title: "Save the JSON output as a `.infracanvas` file",
                    detail: "Download the generated JSON block (or save it from TextEdit in Plain Text mode) with a `.infracanvas` filename, then double-click it to open in InfraCanvas."
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Option B: Quick Mermaid Flowchart Import")
                        .font(.headline)
                    Spacer()
                    Button("Copy Mermaid Prompt") {
                        copyText(AIWorkflowGuide.mermaidStarterPrompt, label: "Mermaid prompt copied")
                    }
                    .controlSize(.small)

                    Button("Open Mermaid Import…") {
                        dismiss()
                        boardStore.isShowingMermaidImport = true
                    }
                    .controlSize(.small)
                }

                stepCard(
                    number: 1,
                    title: "Ask any AI for a Mermaid flowchart",
                    detail: "Ask your AI for a `flowchart LR` or `graph TD` diagram (or click \"Copy Mermaid Prompt\" above)."
                )

                stepCard(
                    number: 2,
                    title: "Paste directly into InfraCanvas",
                    detail: "Choose File → Import → Mermaid… in InfraCanvas and paste the Mermaid snippet. InfraCanvas automatically creates nodes, subgraphs, and connectors and lays them out for you."
                )
            }

            infoBanner(
                symbol: "arrow.triangle.2.circlepath",
                tint: .green,
                title: "Tip: Iterating on an existing board",
                message: "You can also paste an existing `.infracanvas` file back into your AI (or let your CLI agent edit it in place) to add components, reorganize zones, or fill in Shape Data metadata."
            )
        }
    }

    private var starterPromptContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("InfraCanvas AI Starter Prompt (Schema v\(BoardDocument.currentSchemaVersion))")
                        .font(.headline)
                    Text("Self-contained schema and layout rules you can paste into any AI assistant.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    copyText(AIWorkflowGuide.starterPrompt, label: "Starter prompt copied")
                } label: {
                    Label("Copy Prompt", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
            }

            Text(AIWorkflowGuide.starterPrompt)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                )
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                NSWorkspace.shared.open(AIWorkflowGuide.aiWikiPageURL)
            } label: {
                Label("GitHub Wiki", systemImage: "book")
            }

            if let copiedFeedback {
                Label(copiedFeedback, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    .transition(.opacity)
            }

            Spacer()

            Button {
                copyText(AIWorkflowGuide.starterPrompt, label: "Starter prompt copied")
            } label: {
                Label("Copy Starter Prompt", systemImage: "doc.on.doc")
            }

            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func infoBanner(symbol: String, tint: Color, title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SafeSymbolImage(name: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(LocalizedStringKey(message))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        )
    }

    private func stepCard(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: Circle())
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title))
                    .font(.subheadline.weight(.semibold))
                Text(LocalizedStringKey(detail))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
    }

    private func examplePromptRow(_ example: AIWorkflowGuide.ExamplePrompt) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(example.title)
                    .font(.subheadline.weight(.semibold))
                Text(example.prompt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Copy") {
                let combined = AIWorkflowGuide.starterPrompt.replacingOccurrences(
                    of: "[Describe the architecture, network, or workflow you want InfraCanvas to build here.]",
                    with: example.prompt
                )
                copyText(combined, label: "Copied \"\(example.title)\" prompt")
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
        )
    }

    private func copyText(_ text: String, label: String) {
        AIWorkflowGuide.copyToPasteboard(text)
        withAnimation(.easeInOut(duration: 0.15)) {
            copiedFeedback = label
        }
    }
}
