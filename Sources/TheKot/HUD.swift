import AppKit

/// A short on-screen notice in the style of the system volume / brightness HUD.
@MainActor
final class HUD {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    /// `duration`: how long the notice stays; longer for messages that need reading, like a new version.
    func show(_ text: String, symbol: String, duration: TimeInterval = 1.2) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let content = makeContent(text: text, symbol: symbol)
        panel.contentView = content
        let size = content.fittingSize
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.minY + frame.height * 0.18,
                                  width: size.width, height: size.height), display: true)
        }

        hideWork?.cancel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.3
                    self?.panel?.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated { self?.panel?.orderOut(nil) }
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }

    private func makeContent(text: String, symbol: String) -> NSView {
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 18
        background.layer?.masksToBounds = true

        let image = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        image.symbolConfiguration = .init(pointSize: 28, weight: .medium)
        image.contentTintColor = .labelColor

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        // A wrapping label reports no width of its own, and the stack then hugs it edge to edge;
        // measure the text and pin the width so the side padding stays.
        let textWidth = ceil((text as NSString).boundingRect(
            with: NSSize(width: 360, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin], attributes: [.font: label.font!]
        ).width) + 8  // the text field's own inner padding
        label.preferredMaxLayoutWidth = textWidth
        label.widthAnchor.constraint(equalToConstant: textWidth).isActive = true
        label.textColor = .labelColor
        label.alignment = .center

        // Without the name a notice doesn't say which app it is about.
        let title = NSTextField(labelWithString: "the kot")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = NSColor.labelColor.withAlphaComponent(0.7)
        title.alignment = .center

        let stack = NSStackView(views: [title, image, label])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(10, after: title)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 40, bottom: 22, right: 40)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            background.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            // A centered vertical stack doesn't enforce its side insets, so keep the padding explicitly.
            background.widthAnchor.constraint(greaterThanOrEqualTo: label.widthAnchor, constant: 80),
        ])
        return background
    }
}
