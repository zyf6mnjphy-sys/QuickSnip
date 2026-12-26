import AppKit
import SwiftUI

struct QuickSnipStatus: Equatable {
    let captureHotKey: String
    let pinHotKey: String
    let pinCount: Int
    let access: ScreenCaptureAccess
    var hasPermission: Bool { access == .granted }
    let launchAtLogin: Bool
}

final class QuickSnipPanelModel: ObservableObject {
    @Published var status: QuickSnipStatus

    init(status: QuickSnipStatus) {
        self.status = status
    }
}

final class QuickSnipDetailPanel: NSPanel, NSWindowDelegate {
    private let hosting: NSHostingView<QuickSnipPanelView>
    private var outsideClick: Any?

    init(content: QuickSnipPanelView) {
        hosting = NSHostingView(rootView: content)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 12
        material.layer?.masksToBounds = true
        material.layer?.borderWidth = 0.75
        material.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        hosting.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: material.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: material.bottomAnchor)
        ])
        contentView = material
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        delegate = self
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show(under anchor: NSRect) {
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8),
                    max(visible.minX + 8, visible.maxX - size.width - 8))
        let y = max(visible.minY + 8, min(anchor.minY - 5, visible.maxY) - size.height)
        setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.dismiss()
        }
    }

    func dismiss() {
        if let outsideClick {
            NSEvent.removeMonitor(outsideClick)
            self.outsideClick = nil
        }
        if isVisible { orderOut(nil) }
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }
    func windowDidResignKey(_ notification: Notification) { dismiss() }
}

struct QuickSnipPanelView: View {
    @ObservedObject var model: QuickSnipPanelModel
    let capture: () -> Void
    let pin: () -> Void
    let closePins: () -> Void
    let requestPermission: () -> Void
    let openPermissionSettings: () -> Void
    let setLaunchAtLogin: (Bool) -> Void
    let openSettings: () -> Void
    let quit: () -> Void
    let backToHub: (() -> Void)?

    init(
        model: QuickSnipPanelModel,
        capture: @escaping () -> Void,
        pin: @escaping () -> Void,
        closePins: @escaping () -> Void,
        requestPermission: @escaping () -> Void,
        openPermissionSettings: @escaping () -> Void,
        setLaunchAtLogin: @escaping (Bool) -> Void,
        openSettings: @escaping () -> Void,
        quit: @escaping () -> Void,
        backToHub: (() -> Void)? = nil
    ) {
        self.model = model
        self.capture = capture
        self.pin = pin
        self.closePins = closePins
        self.requestPermission = requestPermission
        self.openPermissionSettings = openPermissionSettings
        self.setLaunchAtLogin = setLaunchAtLogin
        self.openSettings = openSettings
        self.quit = quit
        self.backToHub = backToHub
    }

    private var permissionText: String { model.status.hasPermission ? "已授权" : "未授权" }
    private var permissionColor: Color { model.status.hasPermission ? .green : .orange }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                if let backToHub {
                    Button(action: backToHub) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("返回 ToolHub")
                    .accessibilityLabel("返回 ToolHub")
                }
                Image(systemName: "scissors")
                    .foregroundStyle(.tint)
                Text("QuickSnip").font(.system(size: 13, weight: .bold))
                Text(permissionText)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(permissionColor)
                    .background(permissionColor.opacity(0.14), in: Capsule())
                Spacer()
                Button {
                    MacUpdater.shared.check()
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("检查更新…")
                .accessibilityLabel("检查更新…")
                Button(action: quit) {
                    Image(systemName: "power")
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("退出 QuickSnip")
                .accessibilityLabel("退出 QuickSnip")
            }
            .lineLimit(1)

            HStack(spacing: 7) {
                actionCard("快速截图", icon: "viewfinder", hotkey: model.status.captureHotKey, action: capture)
                actionCard("剪贴板贴图", icon: "pin", hotkey: model.status.pinHotKey, action: pin)
            }

            VStack(spacing: 6) {
                HStack {
                    Label("当前贴图", systemImage: "pin")
                    Spacer()
                    Text("\(model.status.pinCount) 张").monospacedDigit().foregroundStyle(.secondary)
                    Button("关闭全部", action: closePins)
                        .disabled(model.status.pinCount == 0)
                }
                HStack {
                    Label("屏幕录制权限", systemImage: "lock")
                    Spacer()
                    if model.status.hasPermission {
                        Text(permissionText).foregroundStyle(permissionColor)
                    } else {
                        Button(model.status.access == .needsRequest ? "申请授权" : "重新申请", action: requestPermission)
                        Button("系统设置", action: openPermissionSettings)
                    }
                }
                Toggle(isOn: Binding(get: { model.status.launchAtLogin }, set: setLaunchAtLogin)) {
                    Label("开机自启", systemImage: "sunrise")
                }
                .toggleStyle(.switch)
                Divider()
                Button(action: openSettings) {
                    HStack {
                        Label("快捷键与设置...", systemImage: "gearshape")
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 11))
            .controlSize(.mini)
        }
        .padding(11)
        .frame(width: 320)
    }

    private func actionCard(_ title: String, icon: String, hotkey: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(.tint)
                Text(title).font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 2)
                Text(hotkey)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
            .lineLimit(1)
            .padding(8)
            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
