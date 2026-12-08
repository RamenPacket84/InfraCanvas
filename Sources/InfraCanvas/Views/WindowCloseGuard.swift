import AppKit
import SwiftUI

struct WindowCloseGuard: NSViewRepresentable {
    var isDocumentEdited: Bool
    var representedURL: URL?
    var shouldClose: () -> Bool
    var onTextInputFocusChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            shouldClose: shouldClose,
            onTextInputFocusChanged: onTextInputFocusChanged
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        attach(from: view, context: context)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.shouldClose = shouldClose
        context.coordinator.onTextInputFocusChanged = onTextInputFocusChanged
        attach(from: view, context: context)
    }

    private func attach(from view: NSView, context: Context) {
        let isEdited = isDocumentEdited
        let url = representedURL
        let coordinator = context.coordinator

        DispatchQueue.main.async {
            guard let window = view.window else { return }
            coordinator.attach(to: window)
            if window.isDocumentEdited != isEdited {
                window.isDocumentEdited = isEdited
            }
            if window.representedURL != url {
                window.representedURL = url
            }
        }
    }
}

extension WindowCloseGuard {
    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var shouldClose: () -> Bool
        var onTextInputFocusChanged: (Bool) -> Void

        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private weak var forwardedDelegate: NSWindowDelegate?
        private var firstResponderObservation: NSKeyValueObservation?

        init(
            shouldClose: @escaping () -> Bool,
            onTextInputFocusChanged: @escaping (Bool) -> Void
        ) {
            self.shouldClose = shouldClose
            self.onTextInputFocusChanged = onTextInputFocusChanged
        }

        func attach(to window: NSWindow) {
            if window.delegate !== self {
                if let existingDelegate = window.delegate, !(existingDelegate is Coordinator) {
                    forwardedDelegate = existingDelegate
                }
                window.delegate = self
            }

            guard observedWindow !== window else { return }
            observedWindow = window
            firstResponderObservation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] window, _ in
                Task { @MainActor [weak self, weak window] in
                    guard let self, let window else { return }
                    self.onTextInputFocusChanged(window.firstResponder is NSText)
                }
            }
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard shouldClose() else { return false }
            return forwardedDelegate?.windowShouldClose?(sender) ?? true
        }

        override func responds(to aSelector: Selector!) -> Bool {
            if super.responds(to: aSelector) {
                return true
            }
            return forwardedDelegate?.responds(to: aSelector) ?? false
        }

        override func forwardingTarget(for aSelector: Selector!) -> Any? {
            if let forwardedDelegate, forwardedDelegate.responds(to: aSelector) {
                return forwardedDelegate
            }
            return super.forwardingTarget(for: aSelector)
        }
    }
}
