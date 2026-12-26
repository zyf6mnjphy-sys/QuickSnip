import AppKit
import Carbon

final class HotKeyRecorderView: NSControl {
    var combo: HotKeyCombo {
        didSet { needsDisplay = true }
    }
    var onComboChanged: ((HotKeyCombo) -> Void)?

    private var isRecording = false {
        didSet {
            if isRecording {
                HotKeyManager.shared.pause()
            } else {
                HotKeyManager.shared.resume()
            }
            needsDisplay = true
        }
    }

    init(combo: HotKeyCombo) {
        self.combo = combo
        super.init(frame: NSRect(x: 0, y: 0, width: 170, height: 30))
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isRecording.toggle()
    }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            isRecording = false
        }
        return super.resignFirstResponder()
    }

    func cancelRecordingIfNeeded() {
        if isRecording {
            isRecording = false
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isRecording {
            return captureKeyEvent(event)
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if isRecording {
            _ = captureKeyEvent(event)
        } else {
            super.keyDown(with: event)
        }
    }

    private func captureKeyEvent(_ event: NSEvent) -> Bool {
        let keyCode = UInt32(event.keyCode)

        if keyCode == UInt32(kVK_Escape) {
            isRecording = false
            return true
        }

        // Ignore pure modifier keys
        let modifierOnlyKeyCodes: Set<UInt32> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        if modifierOnlyKeyCodes.contains(keyCode) {
            return true
        }

        let mods = HotKeyCombo.carbonModifiers(from: event.modifierFlags)
        // Require either a function key (F1-F20) or at least one modifier key
        if mods == 0 && !HotKeyCombo.isFunctionKey(keyCode) {
            NSSound.beep()
            return true
        }

        let newCombo = HotKeyCombo(keyCode: keyCode, carbonModifiers: mods)
        combo = newCombo
        isRecording = false
        onComboChanged?(newCombo)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = CGPath(roundedRect: rect, cornerWidth: 7, cornerHeight: 7, transform: nil)

        if isRecording {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.8)
        } else {
            ctx.setFillColor(NSColor.controlBackgroundColor.cgColor)
            ctx.setStrokeColor(NSColor.separatorColor.cgColor)
            ctx.setLineWidth(1.0)
        }

        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)

        let text = isRecording ? "请按下快捷键... (Esc取消)" : combo.displayString
        let font = isRecording
            ? NSFont.systemFont(ofSize: 11.5, weight: .medium)
            : NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
        let color = isRecording ? NSColor.controlAccentColor : NSColor.labelColor

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let nsText = text as NSString
        let size = nsText.size(withAttributes: attrs)
        nsText.draw(
            at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
            withAttributes: attrs
        )
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private var captureRecorder: HotKeyRecorderView!
    private var pinRecorder: HotKeyRecorderView!
    private var statusLabel: NSTextField!
    private var permissionBadge: NSTextField!
    private var promptAuthBtn: NSButton!
    var onRequestPermission: (() -> Void)?
    private var launchAtLoginCheckbox: NSButton!
    private var magnifierCheckbox: NSButton!
    private var toastCheckbox: NSButton!
    private var highDPICheckbox: NSButton!
    private var saveFolderLabel: NSTextField!

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 496, height: 556),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "QuickSnip 设置"
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        setupUI()
        refreshPermissionStatus()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(syncLaunchAtLoginCheckbox),
            name: LaunchAtLoginManager.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshPermissionStatus),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func windowWillClose(_ notification: Notification) {
        captureRecorder?.cancelRecordingIfNeeded()
        pinRecorder?.cancelRecordingIfNeeded()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        refreshPermissionStatus()
        syncLaunchAtLoginCheckbox()
        captureRecorder.combo = AppSettings.shared.captureHotKey
        pinRecorder.combo = AppSettings.shared.pinHotKey
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])

        // Section 1: Hotkeys
        root.addArrangedSubview(sectionHeader("全局快捷键"))

        captureRecorder = HotKeyRecorderView(combo: AppSettings.shared.captureHotKey)
        captureRecorder.onComboChanged = { [weak self] newCombo in
            AppSettings.shared.captureHotKey = newCombo
            self?.reRegisterHotKeys()
        }
        let resetCaptureBtn = NSButton(title: "默认 (F1)", target: self, action: #selector(resetCaptureHotKey))
        resetCaptureBtn.bezelStyle = .rounded
        root.addArrangedSubview(hotKeyRow(title: "快速截图：", recorder: captureRecorder, resetButton: resetCaptureBtn))

        pinRecorder = HotKeyRecorderView(combo: AppSettings.shared.pinHotKey)
        pinRecorder.onComboChanged = { [weak self] newCombo in
            AppSettings.shared.pinHotKey = newCombo
            self?.reRegisterHotKeys()
        }
        let resetPinBtn = NSButton(title: "默认 (F3)", target: self, action: #selector(resetPinHotKey))
        resetPinBtn.bezelStyle = .rounded
        root.addArrangedSubview(hotKeyRow(title: "剪贴板贴图：", recorder: pinRecorder, resetButton: resetPinBtn))

        statusLabel = NSTextField(wrappingLabelWithString: "提示：若 Mac 的 F1 默认调节屏幕亮度，可按 Fn+F1，或在「系统设置 → 键盘」启用标准功能键，或点击上方录制如 ⌥A / ⌃⇧1 等快捷键。")
        statusLabel.font = NSFont.systemFont(ofSize: 11.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.preferredMaxLayoutWidth = 440
        root.addArrangedSubview(statusLabel)

        root.addArrangedSubview(makeSeparator())

        // Section 2: Behavior
        root.addArrangedSubview(sectionHeader("通用与截图"))

        launchAtLoginCheckbox = NSButton(checkboxWithTitle: "开机自动启动 QuickSnip", target: self, action: #selector(toggleLaunchAtLogin))
        launchAtLoginCheckbox.state = LaunchAtLoginManager.shared.isEnabled ? .on : .off
        root.addArrangedSubview(launchAtLoginCheckbox)

        magnifierCheckbox = NSButton(checkboxWithTitle: "截图时显示放大镜和实时取色器（按 C 复制 HEX 色值）", target: self, action: #selector(toggleMagnifier))
        magnifierCheckbox.state = AppSettings.shared.showMagnifier ? .on : .off
        root.addArrangedSubview(magnifierCheckbox)

        toastCheckbox = NSButton(checkboxWithTitle: "复制或保存成功后显示提示浮窗", target: self, action: #selector(toggleToast))
        toastCheckbox.state = AppSettings.shared.showToast ? .on : .off
        root.addArrangedSubview(toastCheckbox)

        highDPICheckbox = NSButton(checkboxWithTitle: "输出 Retina 原图分辨率（取消勾选则按 1x 逻辑像素输出）", target: self, action: #selector(toggleHighDPI))
        highDPICheckbox.state = AppSettings.shared.highDPIOutput ? .on : .off
        root.addArrangedSubview(highDPICheckbox)

        let folderRow = NSStackView()
        folderRow.orientation = .horizontal
        folderRow.spacing = 8
        folderRow.alignment = .centerY

        let folderTitle = NSTextField(labelWithString: "默认保存目录：")
        folderTitle.font = NSFont.systemFont(ofSize: 13)
        saveFolderLabel = NSTextField(labelWithString: AppSettings.shared.saveDirectory.path)
        saveFolderLabel.font = NSFont.systemFont(ofSize: 12)
        saveFolderLabel.textColor = .secondaryLabelColor
        saveFolderLabel.lineBreakMode = .byTruncatingMiddle
        saveFolderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let chooseBtn = NSButton(title: "更改...", target: self, action: #selector(chooseSaveFolder))
        chooseBtn.bezelStyle = .rounded

        folderRow.addArrangedSubview(folderTitle)
        folderRow.addArrangedSubview(saveFolderLabel)
        folderRow.addArrangedSubview(chooseBtn)
        folderRow.widthAnchor.constraint(equalToConstant: 440).isActive = true
        root.addArrangedSubview(folderRow)

        root.addArrangedSubview(makeSeparator())

        // Section 3: Permission
        root.addArrangedSubview(sectionHeader("屏幕录制权限"))

        let permRow = NSStackView()
        permRow.orientation = .horizontal
        permRow.spacing = 10
        permRow.alignment = .centerY

        permissionBadge = NSTextField(labelWithString: "检测中...")
        permissionBadge.font = NSFont.systemFont(ofSize: 13, weight: .medium)

        promptAuthBtn = NSButton(title: "申请授权", target: self, action: #selector(triggerDirectAuthPrompt))
        promptAuthBtn.bezelStyle = .rounded

        let openSettingsBtn = NSButton(title: "打开系统设置", target: self, action: #selector(openPermissionSettings))
        openSettingsBtn.bezelStyle = .rounded

        let refreshBtn = NSButton(title: "刷新", target: self, action: #selector(refreshPermissionStatus))
        refreshBtn.bezelStyle = .rounded

        permRow.addArrangedSubview(permissionBadge)
        permRow.addArrangedSubview(promptAuthBtn)
        permRow.addArrangedSubview(openSettingsBtn)
        permRow.addArrangedSubview(refreshBtn)
        root.addArrangedSubview(permRow)

        root.addArrangedSubview(makeSeparator())

        // Section 4: Cheatsheet
        let tips = NSTextField(wrappingLabelWithString: """
        常用快捷键（参考 Snipaste）：
        • Ctrl+C / ⌘C / Enter / 双击选区：复制截图到剪贴板
        • Ctrl+T / ⌘T / F3：将选区贴在屏幕上（滚轮缩放，双击关闭）
        • Ctrl+S / ⌘S：保存为 PNG    • Ctrl+Z / ⌘Z：撤销标注
        • Esc：退出截图    • 右键：取消选区 / 退出    • 方向键：微调选区
        """)
        tips.font = NSFont.systemFont(ofSize: 11.5)
        tips.textColor = .secondaryLabelColor
        tips.preferredMaxLayoutWidth = 440
        root.addArrangedSubview(tips)
    }

    private func sectionHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        label.textColor = .labelColor
        return label
    }

    private func makeSeparator() -> NSBox {
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 440).isActive = true
        return sep
    }

    private func hotKeyRow(title: String, recorder: HotKeyRecorderView, resetButton: NSButton) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 13)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 92).isActive = true

        recorder.translatesAutoresizingMaskIntoConstraints = false
        recorder.widthAnchor.constraint(equalToConstant: 195).isActive = true
        recorder.heightAnchor.constraint(equalToConstant: 30).isActive = true

        row.addArrangedSubview(label)
        row.addArrangedSubview(recorder)
        row.addArrangedSubview(resetButton)
        return row
    }

    private func reRegisterHotKeys() {
        let (captureOK, pinOK) = HotKeyManager.shared.registerFromSettings()
        if !captureOK || !pinOK {
            statusLabel.stringValue = "⚠️ 部分快捷键注册失败（可能与系统或其他软件冲突），请尝试更换其他组合键。"
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.stringValue = "✅ 快捷键已生效：截图 \(AppSettings.shared.captureHotKey.displayString)，贴图 \(AppSettings.shared.pinHotKey.displayString)。"
            statusLabel.textColor = .systemGreen
        }
    }

    @objc private func resetCaptureHotKey() {
        AppSettings.shared.captureHotKey = .defaultCapture
        captureRecorder.combo = .defaultCapture
        reRegisterHotKeys()
    }

    @objc private func resetPinHotKey() {
        AppSettings.shared.pinHotKey = .defaultPin
        pinRecorder.combo = .defaultPin
        reRegisterHotKeys()
    }

    @objc private func syncLaunchAtLoginCheckbox() {
        launchAtLoginCheckbox?.state = LaunchAtLoginManager.shared.isEnabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        let targetState = (launchAtLoginCheckbox.state == .on)
        let result = LaunchAtLoginManager.shared.setEnabled(targetState)
        switch result {
        case .success:
            ToastHUD.shared.show(LaunchAtLoginManager.shared.statusDescription ?? (targetState ? "已开启开机自启" : "已关闭开机自启"))
        case .failure(let error):
            launchAtLoginCheckbox.state = LaunchAtLoginManager.shared.isEnabled ? .on : .off
            ToastHUD.shared.show("设置开机自启失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }

    @objc private func toggleMagnifier() {
        AppSettings.shared.showMagnifier = (magnifierCheckbox.state == .on)
    }

    @objc private func toggleToast() {
        AppSettings.shared.showToast = (toastCheckbox.state == .on)
    }

    @objc private func toggleHighDPI() {
        AppSettings.shared.highDPIOutput = (highDPICheckbox.state == .on)
    }

    @objc private func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = AppSettings.shared.saveDirectory

        if panel.runModal() == .OK, let url = panel.url {
            AppSettings.shared.saveDirectory = url
            saveFolderLabel.stringValue = url.path
        }
    }

    @objc private func triggerDirectAuthPrompt() {
        onRequestPermission?()
    }

    @objc private func openPermissionSettings() {
        ScreenCaptureService.shared.openScreenRecordingSettings()
    }

    @objc func refreshPermissionStatus() {
        let access = ScreenCaptureService.shared.access
        promptAuthBtn.isHidden = access == .granted
        promptAuthBtn.title = access == .needsRequest ? "申请授权" : "重新申请"
        if access == .granted {
            permissionBadge.stringValue = "● 已授权"
            permissionBadge.textColor = .systemGreen
        } else {
            permissionBadge.stringValue = "● 未授权"
            permissionBadge.textColor = .systemOrange
        }
    }
}
