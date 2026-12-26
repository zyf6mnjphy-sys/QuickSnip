import AppKit
import Carbon
import UniformTypeIdentifiers

final class PinWindowManager {
    static let shared = PinWindowManager()
    static let countDidChange = Notification.Name("QuickSnipPinCountDidChange")
    private(set) var windows: [PinWindow] = [] {
        didSet {
            if windows.count != oldValue.count {
                NotificationCenter.default.post(name: Self.countDidChange, object: self)
            }
        }
    }

    func pin(cgImage: CGImage, logicalSize: CGSize, at screenRect: NSRect) {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = logicalSize
        let image = NSImage(size: logicalSize)
        image.addRepresentation(rep)

        let window = PinWindow(image: image, cgImage: cgImage, logicalSize: logicalSize, frame: screenRect)
        window.onClose = { [weak self, weak window] in
            guard let self = self, let window = window else { return }
            self.windows.removeAll { $0 === window }
        }
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func pinFromClipboard() -> Bool {
        guard let image = ClipboardHelper.readImageFromClipboard() else {
            return false
        }
        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return false
        }

        let mouseScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = mouseScreen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)

        var size = image.size
        let maxW = visible.width * 0.75
        let maxH = visible.height * 0.75
        if size.width > maxW || size.height > maxH {
            let ratio = min(maxW / max(1, size.width), maxH / max(1, size.height))
            size = NSSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        }

        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        )
        pin(cgImage: cgImage, logicalSize: size, at: NSRect(origin: origin, size: size))
        return true
    }

    func closeAll() {
        let current = windows
        windows.removeAll()
        for win in current {
            win.close()
        }
    }
}

final class PinWindow: NSPanel {
    var onClose: (() -> Void)?
    private let pinView: PinContentView

    init(image: NSImage, cgImage: CGImage, logicalSize: CGSize, frame: NSRect) {
        self.pinView = PinContentView(image: image, cgImage: cgImage, baseSize: logicalSize)

        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.contentView = pinView
        self.pinView.ownerWindow = self
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func close() {
        super.close()
        onClose?()
    }
}

final class PinContentView: NSView {
    weak var ownerWindow: PinWindow?

    private let image: NSImage
    private let cgImage: CGImage
    private let baseSize: CGSize
    private var zoomScale: CGFloat = 1.0
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(image: NSImage, cgImage: CGImage, baseSize: CGSize) {
        self.image = image
        self.cgImage = cgImage
        self.baseSize = baseSize
        super.init(frame: NSRect(origin: .zero, size: baseSize))
        wantsLayer = true
        layer?.cornerRadius = 2
        layer?.masksToBounds = true
        layer?.borderWidth = 1.5
        layer?.borderColor = NSColor(calibratedRed: 0.0, green: 0.68, blue: 1.0, alpha: 0.65).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.borderColor = NSColor(calibratedRed: 0.0, green: 0.68, blue: 1.0, alpha: 0.95).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.borderColor = NSColor(calibratedRed: 0.0, green: 0.68, blue: 1.0, alpha: 0.45).cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds)
    }

    override func mouseDown(with event: NSEvent) {
        ownerWindow?.makeKeyAndOrderFront(nil)
        ownerWindow?.makeFirstResponder(self)
        if event.clickCount == 2 {
            ownerWindow?.close()
            return
        }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.05 else { return }

        let factor: CGFloat = delta > 0 ? 1.08 : (1.0 / 1.08)
        let newScale = max(0.2, min(5.0, zoomScale * factor))
        applyZoom(newScale)
    }

    private func applyZoom(_ newScale: CGFloat) {
        guard let win = ownerWindow else { return }
        zoomScale = newScale
        let newW = max(40, (baseSize.width * zoomScale).rounded())
        let newH = max(40, (baseSize.height * zoomScale).rounded())

        let oldFrame = win.frame
        let newOrigin = NSPoint(
            x: oldFrame.midX - newW / 2,
            y: oldFrame.midY - newH / 2
        )
        win.setFrame(NSRect(origin: newOrigin, size: NSSize(width: newW, height: newH)), display: true)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) {
            super.keyDown(with: event)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let keyCode = Int(event.keyCode)
        let mods = event.modifierFlags.intersection([.control, .command, .option, .shift])

        if keyCode == kVK_Escape {
            ownerWindow?.close()
            return true
        }
        if keyCode == kVK_ANSI_C && (mods == .control || mods == .command) {
            copyPinnedImage()
            return true
        }
        if keyCode == kVK_ANSI_S && (mods == .control || mods == .command) {
            savePinnedImage()
            return true
        }
        return false
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()

        let copyItem = NSMenuItem(title: "复制图片 (Ctrl+C / ⌘C)", action: #selector(copyPinnedImage), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let saveItem = NSMenuItem(title: "另存为 PNG...", action: #selector(savePinnedImage), keyEquivalent: "")
        saveItem.target = self
        menu.addItem(saveItem)

        menu.addItem(NSMenuItem.separator())

        let resetItem = NSMenuItem(title: "重置缩放 (100%)", action: #selector(resetZoom), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        let opacityItem = NSMenuItem(title: "不透明度", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for pct in [100, 80, 60, 40] {
            let item = NSMenuItem(title: "\(pct)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.tag = pct
            item.target = self
            opacityMenu.addItem(item)
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        menu.addItem(NSMenuItem.separator())

        let closeItem = NSMenuItem(title: "关闭贴图 (双击 / Esc)", action: #selector(closePin), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)

        return menu
    }

    @objc private func copyPinnedImage() {
        ClipboardHelper.copyImage(cgImage, logicalSize: baseSize)
        ToastHUD.shared.show("已复制贴图到剪贴板")
    }

    @objc private func savePinnedImage() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = AppSettings.shared.saveDirectory
        panel.nameFieldStringValue = ClipboardHelper.defaultFilename()
        panel.level = .modalPanel

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url,
           let data = ClipboardHelper.pngData(from: cgImage, logicalSize: baseSize) {
            do {
                try data.write(to: url)
                ToastHUD.shared.show("已保存：\(url.lastPathComponent)")
            } catch {
                ToastHUD.shared.show("保存失败", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    @objc private func resetZoom() {
        applyZoom(1.0)
    }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        ownerWindow?.alphaValue = CGFloat(sender.tag) / 100.0
    }

    @objc private func closePin() {
        ownerWindow?.close()
    }
}
