import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, CaptureOverlayDelegate {
    private var statusItem: NSStatusItem?
    private var captureMenuItem: NSMenuItem!
    private var pinMenuItem: NSMenuItem!
    private var closePinsMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!
    private var permissionMenuItem: NSMenuItem!

    private var settingsController: SettingsWindowController?
    private var overlayWindows: [CaptureOverlayWindow] = []
    private var isCapturing = false
    private var hubBridge: ToolHubBridge?
    private lazy var detailModel = QuickSnipPanelModel(status: currentStatus())
    private var detailPanel: QuickSnipDetailPanel?
    private var permissionTimer: Timer?
    private var requestingPermission = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ToolHubBridge.hasEarlierInstance(of: "com.quicksnip.app") {
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.accessory)

        setupHotKeys()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: AppSettings.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: LaunchAtLoginManager.didChangeNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(loginItemChangedExternally),
            name: LaunchAtLoginManager.externalChange, object: nil, suspensionBehavior: .deliverImmediately
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: PinWindowManager.countDidChange,
            object: nil
        )

        let hubBridge = ToolHubBridge(
            tool: "quicksnip",
            onMergedMode: { [weak self] in self?.setMergedMode($0) },
            onRequestStatus: { [weak self] in self?.publishHubStatus() },
            onCommand: { [weak self] in self?.handleHubCommand($0, anchorRect: $1) }
        )
        self.hubBridge = hubBridge
        hubBridge.start()
        MacUpdater.shared.start()

        // Screen Recording changes in System Settings have no application notification.
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(checkPermission), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer

        let captureKey = AppSettings.shared.captureHotKey.displayString
        ToastHUD.shared.show("QuickSnip 已启动 · 按 \(captureKey) 快速截图", icon: "scissors")
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self, name: LaunchAtLoginManager.externalChange, object: nil)
        permissionTimer?.invalidate()
        hubBridge?.stop()
        closeDetailPanel()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if hubBridge != nil { checkPermission() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = statusItem
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "scissors", accessibilityDescription: "QuickSnip") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "✂︎"
            }
            button.toolTip = "QuickSnip 快速截图"
        }

        let menu = NSMenu()
        menu.delegate = self

        captureMenuItem = NSMenuItem(title: "", action: #selector(startCapture), keyEquivalent: "")
        captureMenuItem.target = self
        menu.addItem(captureMenuItem)

        pinMenuItem = NSMenuItem(title: "", action: #selector(pinFromClipboard), keyEquivalent: "")
        pinMenuItem.target = self
        menu.addItem(pinMenuItem)

        menu.addItem(NSMenuItem.separator())

        closePinsMenuItem = NSMenuItem(title: "关闭所有贴图", action: #selector(closeAllPins), keyEquivalent: "")
        closePinsMenuItem.target = self
        menu.addItem(closePinsMenuItem)

        menu.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(title: "快捷键与设置...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(MacUpdater.shared.menuItem())

        launchAtLoginMenuItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginMenuItem.target = self
        menu.addItem(launchAtLoginMenuItem)

        permissionMenuItem = NSMenuItem(title: "", action: #selector(requestPermissionFromMenu), keyEquivalent: "")
        permissionMenuItem.target = self
        menu.addItem(permissionMenuItem)
        let recordingSettings = NSMenuItem(title: "打开屏幕录制设置…", action: #selector(openRecordingSettings), keyEquivalent: "")
        recordingSettings.target = self
        menu.addItem(recordingSettings)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 QuickSnip", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        refreshMenuTitles()
    }

    private func refreshMenuTitles() {
        guard statusItem != nil else { return }
        let captureStr = AppSettings.shared.captureHotKey.displayString
        let pinStr = AppSettings.shared.pinHotKey.displayString
        captureMenuItem.title = "快速截图 (\(captureStr))"
        pinMenuItem.title = "剪贴板贴图 (\(pinStr))"

        let pinCount = PinWindowManager.shared.windows.count
        closePinsMenuItem.title = pinCount > 0 ? "关闭所有贴图 (\(pinCount))" : "关闭所有贴图"
        closePinsMenuItem.isEnabled = pinCount > 0

        launchAtLoginMenuItem.state = LaunchAtLoginManager.shared.isEnabled ? .on : .off

        switch ScreenCaptureService.shared.access {
        case .granted: permissionMenuItem.title = "屏幕录制权限：已授权"
        case .needsRequest: permissionMenuItem.title = "申请屏幕录制权限…"
        case .needsSettings: permissionMenuItem.title = "重新申请屏幕录制权限…"
        }
    }

    private func setupHotKeys() {
        HotKeyManager.shared.onCaptureTriggered = { [weak self] in
            self?.startCapture()
        }
        HotKeyManager.shared.onPinTriggered = { [weak self] in
            self?.pinFromClipboard()
        }
        HotKeyManager.shared.registerFromSettings()
    }

    @objc private func settingsDidChange() {
        refreshMenuTitles()
        publishHubStatus()
    }

    @objc private func loginItemChangedExternally() {
        // Refresh from the actual service status, never from an IPC payload.
        NotificationCenter.default.post(name: LaunchAtLoginManager.didChangeNotification, object: nil)
    }

    @objc private func checkPermission() {
        if ScreenCaptureService.shared.access != detailModel.status.access { publishHubStatus() }
    }

    private func currentStatus() -> QuickSnipStatus {
        QuickSnipStatus(
            captureHotKey: AppSettings.shared.captureHotKey.displayString,
            pinHotKey: AppSettings.shared.pinHotKey.displayString,
            pinCount: PinWindowManager.shared.windows.count,
            access: ScreenCaptureService.shared.access,
            launchAtLogin: LaunchAtLoginManager.shared.isEnabled
        )
    }

    private func publishHubStatus() {
        let status = currentStatus()
        if detailModel.status.access != status.access {
            refreshMenuTitles()
            settingsController?.refreshPermissionStatus()
        }
        if detailModel.status != status { detailModel.status = status }
        hubBridge?.publish([
            "captureHotKey": status.captureHotKey,
            "pinHotKey": status.pinHotKey,
            "pinCount": status.pinCount,
            "hasPermission": status.hasPermission,
            "launchAtLogin": status.launchAtLogin
        ])
    }

    private func setMergedMode(_ merged: Bool) {
        if merged, let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        } else if !merged, statusItem == nil {
            closeDetailPanel()
            setupMenuBar()
        }
    }

    private func handleHubCommand(_ action: String, anchorRect: NSRect?) {
        switch action {
        case "openPanel":
            if let anchorRect { showDetailPanel(anchorRect: anchorRect) }
        case "closePanel": closeDetailPanel()
        case "requestPermission": requestPermissionFromMenu()
        case "capture": captureFromPanel()
        case "pinClipboard":
            closeDetailPanel()
            pinFromClipboard()
        case "closeAllPins": closeAllPins()
        case "openSettings":
            closeDetailPanel()
            openSettings()
        case "quit": quitApp()
        default: break
        }
    }

    private func showDetailPanel(anchorRect: NSRect) {
        closeDetailPanel()
        publishHubStatus()
        let view = QuickSnipPanelView(
            model: detailModel,
            capture: { [weak self] in self?.captureFromPanel() },
            pin: { [weak self] in self?.handleHubCommand("pinClipboard", anchorRect: nil) },
            closePins: { [weak self] in self?.closeAllPins() },
            requestPermission: { [weak self] in self?.requestPermissionFromMenu() },
            openPermissionSettings: { [weak self] in self?.openRecordingSettings() },
            setLaunchAtLogin: { [weak self] in self?.setLaunchAtLogin($0) },
            openSettings: { [weak self] in self?.handleHubCommand("openSettings", anchorRect: nil) },
            quit: { [weak self] in self?.quitApp() },
            backToHub: { [weak self] in
                guard let self else { return }
                self.closeDetailPanel()
                self.hubBridge?.returnToHub()
            }
        )
        let panel = QuickSnipDetailPanel(content: view)
        detailPanel = panel
        panel.show(under: anchorRect)
    }

    private func closeDetailPanel() {
        detailPanel?.dismiss()
        detailPanel = nil
    }

    private func captureFromPanel() {
        closeDetailPanel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.startCapture()
        }
    }

    // MARK: - Capture Flow

    @objc func startCapture() {
        guard !requestingPermission else { return }
        guard !isCapturing else {
            focusOverlayUnderMouse()
            return
        }
        isCapturing = true

        Task { @MainActor in
            let service = ScreenCaptureService.shared
            let initialAccess = service.access
            if initialAccess != .granted { await activateForPermission() }
            do {
                let capturedScreens = try await service.captureAllScreens()
                checkPermission()
                presentOverlays(for: capturedScreens)
            } catch is CancellationError {
                isCapturing = false
            } catch {
                isCapturing = false
                checkPermission()
                if case ScreenCaptureError.permissionDenied = error, initialAccess == .needsRequest {
                    // The system may still be displaying the first prompt.
                    showPermissionHint()
                } else {
                    handleCaptureError(error)
                }
            }
        }
    }

    private func presentOverlays(for screens: [CapturedScreen]) {
        closeOverlays(resetFlag: false)

        let mousePoint = NSEvent.mouseLocation
        var primaryWindow: CaptureOverlayWindow?

        for captured in screens {
            let win = CaptureOverlayWindow(capturedScreen: captured, delegate: self)
            overlayWindows.append(win)
            if captured.screen.frame.contains(mousePoint) {
                primaryWindow = win
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        for win in overlayWindows {
            win.orderFrontRegardless()
        }

        if let target = primaryWindow ?? overlayWindows.first {
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(target.overlayView)
        }
    }

    private func focusOverlayUnderMouse() {
        let mousePoint = NSEvent.mouseLocation
        if let target = overlayWindows.first(where: { $0.frame.contains(mousePoint) }) ?? overlayWindows.first {
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(target.overlayView)
        }
    }

    private func closeOverlays(resetFlag: Bool = true) {
        let windows = overlayWindows
        overlayWindows.removeAll()
        for win in windows {
            win.orderOut(nil)
        }
        NSCursor.arrow.set()
        if resetFlag {
            isCapturing = false
        }
    }

    private func handleCaptureError(_ error: Error) {
        closeDetailPanel()
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        guard case ScreenCaptureError.permissionDenied = error else {
            alert.messageText = "无法截图"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }

        checkPermission()
        alert.messageText = "需要屏幕录制权限"
        alert.informativeText = "在屏幕录制设置中允许 QuickSnip。若列表中没有它，点击「＋」，将访达中已选中的 QuickSnip 拖入文件选择框。若系统提示重新打开应用，请按提示操作。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { openRecordingSettings() }
    }

    // MARK: - CaptureOverlayDelegate

    func overlayDidBecomeActive(_ window: CaptureOverlayWindow) {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.overlayView)
    }

    func overlayDidRequestClose() {
        closeOverlays()
    }

    func overlayDidCopyImage(_ cgImage: CGImage, logicalSize: CGSize) {
        closeOverlays()
        ClipboardHelper.copyImage(cgImage, logicalSize: logicalSize)
        ToastHUD.shared.show("已复制到剪贴板")
    }

    func overlayDidCopyColorHex(_ hex: String) {
        closeOverlays()
        ClipboardHelper.copyText(hex)
        ToastHUD.shared.show("已复制色值 \(hex)", icon: "eyedropper.halffull")
    }

    func overlayDidRequestSave(_ cgImage: CGImage, logicalSize: CGSize) {
        closeOverlays()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = AppSettings.shared.saveDirectory
        panel.nameFieldStringValue = ClipboardHelper.defaultFilename()
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url,
           let data = ClipboardHelper.pngData(from: cgImage, logicalSize: logicalSize) {
            do {
                try data.write(to: url)
                ToastHUD.shared.show("已保存：\(url.lastPathComponent)")
            } catch {
                ToastHUD.shared.show("保存失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    func overlayDidRequestPin(_ cgImage: CGImage, logicalSize: CGSize, screenRect: NSRect) {
        closeOverlays()
        PinWindowManager.shared.pin(cgImage: cgImage, logicalSize: logicalSize, at: screenRect)
    }

    // MARK: - Menu Actions

    @objc func pinFromClipboard() {
        if !PinWindowManager.shared.pinFromClipboard() {
            ToastHUD.shared.show("剪贴板中没有图片", icon: "info.circle.fill")
        }
    }

    @objc private func closeAllPins() {
        PinWindowManager.shared.closeAll()
    }

    @objc func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController()
            settingsController?.onRequestPermission = { [weak self] in self?.requestPermissionFromMenu() }
        }
        settingsController?.showAndFocus()
    }

    @objc private func toggleLaunchAtLogin() {
        setLaunchAtLogin(!LaunchAtLoginManager.shared.isEnabled)
    }

    private func setLaunchAtLogin(_ target: Bool) {
        switch LaunchAtLoginManager.shared.setEnabled(target) {
        case .success:
            refreshMenuTitles()
            ToastHUD.shared.show(LaunchAtLoginManager.shared.statusDescription ?? (target ? "已开启开机自启" : "已关闭开机自启"))
        case .failure(let error):
            ToastHUD.shared.show("开机自启设置失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }

    private func activateForPermission() async {
        guard !NSApp.isActive else { return }
        NSApp.activate()
        for _ in 0..<10 where !NSApp.isActive {
            try? await Task.sleep(for: .milliseconds(35))
        }
    }

    @objc private func openRecordingSettings() {
        closeDetailPanel()
        ScreenCaptureService.shared.openScreenRecordingSettings()
    }

    private func showPermissionHint() {
        ToastHUD.shared.show("若未弹出提示，可重新申请或打开屏幕录制设置，访达会选中 QuickSnip。", icon: "gearshape.fill")
    }

    @objc private func requestPermissionFromMenu() {
        guard !requestingPermission, !isCapturing else { return }
        requestingPermission = true
        closeDetailPanel()
        // Let the menu or capture alert close before showing any system UI.
        Task { @MainActor [weak self] in
            guard let self else { return }
            let service = ScreenCaptureService.shared
            defer { self.requestingPermission = false }
            if service.access != .granted { await self.activateForPermission() }
            let attempted = service.requestAuthorization()
            self.publishHubStatus()
            if service.access == .granted {
                ToastHUD.shared.show("屏幕录制权限已授权")
            } else if attempted {
                self.showPermissionHint()
            }
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        refreshMenuTitles()
    }
}
