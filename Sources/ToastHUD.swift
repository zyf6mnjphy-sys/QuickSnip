import AppKit

final class ToastHUD {
    static let shared = ToastHUD()

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    func show(_ message: String, icon: String = "checkmark.circle.fill") {
        guard AppSettings.shared.showToast else { return }

        DispatchQueue.main.async { [weak self] in
            self?.present(message: message, icon: icon)
        }
    }

    private func present(message: String, icon: String) {
        dismissWorkItem?.cancel()
        panel?.orderOut(nil)

        let container = NSVisualEffectView()
        container.material = .hudWindow
        container.state = .active
        container.blendingMode = .behindWindow
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            let imageView = NSImageView(image: symbol.withSymbolConfiguration(config) ?? symbol)
            imageView.contentTintColor = NSColor(calibratedRed: 0.25, green: 0.85, blue: 0.55, alpha: 1.0)
            stack.addArrangedSubview(imageView)
        }

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        label.textColor = .white
        stack.addArrangedSubview(label)

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let size = stack.fittingSize
        let mouseScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let screenFrame = mouseScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)

        let origin = NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.minY + 90
        )

        let newPanel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.level = .statusBar
        newPanel.ignoresMouseEvents = true
        newPanel.hasShadow = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.contentView = container
        newPanel.alphaValue = 0
        newPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            newPanel.animator().alphaValue = 1.0
        }

        self.panel = newPanel

        let item = DispatchWorkItem { [weak self, weak newPanel] in
            guard let newPanel = newPanel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                newPanel.animator().alphaValue = 0
            }, completionHandler: {
                newPanel.orderOut(nil)
                if self?.panel === newPanel {
                    self?.panel = nil
                }
            })
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: item)
    }
}
