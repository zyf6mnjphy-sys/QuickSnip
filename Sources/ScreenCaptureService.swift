import AppKit
import CoreGraphics
import ScreenCaptureKit
import UniformTypeIdentifiers

struct CapturedScreen {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let image: CGImage
    let scaleFactor: CGFloat
}

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case noDisplaysFound
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得屏幕录制权限"
        case .noDisplaysFound:
            return "未检测到可用显示器"
        case .captureFailed(let reason):
            return "截屏失败：\(reason)"
        }
    }
}

enum ScreenCaptureAccess {
    case granted
    case needsRequest
    case needsSettings
}

@MainActor
final class ScreenCaptureService {
    static let shared = ScreenCaptureService(
        preflight: CGPreflightScreenCaptureAccess,
        request: CGRequestScreenCaptureAccess,
        loadContent: { try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
    )

    private let preflight: () -> Bool
    private let request: () -> Bool
    private let loadContent: () async throws -> SCShareableContent
    private let uptime: () -> TimeInterval
    private var lastRequest: TimeInterval?
    // Preflight can lag a grant or revocation observed by ScreenCaptureKit.
    private var captureDecision: Bool?

    init(preflight: @escaping () -> Bool, request: @escaping () -> Bool,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         loadContent: @escaping () async throws -> SCShareableContent) {
        self.preflight = preflight
        self.request = request
        self.uptime = uptime
        self.loadContent = loadContent
    }

    var access: ScreenCaptureAccess {
        let current = preflight()
        if captureDecision == current { captureDecision = nil }
        if captureDecision ?? current { return .granted }
        return lastRequest == nil ? .needsRequest : .needsSettings
    }

    private func beginRequest() -> Bool {
        let now = uptime()
        if let lastRequest, now - lastRequest < 1 { return false }
        lastRequest = now
        return true
    }

    // Only an explicit click may retry. A false result can also mean the dialog is still open.
    @discardableResult
    func requestAuthorization() -> Bool {
        guard access != .granted, beginRequest() else { return false }
        if request() { captureDecision = true }
        return true
    }

    func openScreenRecordingSettings() {
        // Only the separate Settings button opens Finder. Never cover a native prompt.
        if access != .granted, Bundle.main.bundleURL.pathExtension == "app" {
            NSWorkspace.shared.selectFile(Bundle.main.bundleURL.path, inFileViewerRootedAtPath: "")
        }
        var panes = ["com.apple.preference.security"]
        if #available(macOS 27.3, *) {
            panes.insert("com.apple.settings.PrivacySecurity.extension", at: 0)
        }
        for pane in panes {
            if let url = URL(string: "x-apple.systempreferences:\(pane)?Privacy_ScreenCapture"),
               NSWorkspace.shared.open(url) { return }
        }
        let alert = NSAlert()
        alert.messageText = "请手动打开系统设置"
        alert.informativeText = "在「隐私与安全性」的屏幕录制设置中允许 QuickSnip。"
        alert.runModal()
    }

    private func captureError(_ error: Error, wasAuthorized: Bool) -> ScreenCaptureError {
        if (error as? SCStreamError)?.code == .userDeclined || (wasAuthorized && access != .granted) {
            captureDecision = false
            return .permissionDenied
        }
        return .captureFailed(error.localizedDescription)
    }

    // An explicit screenshot is itself a native permission request. Don't also call
    // CGRequest here, and don't block a real capture just because preflight is stale.
    func loadForCapture<Content>(_ load: () async throws -> Content) async throws -> Content {
        let wasAuthorized = access == .granted
        guard wasAuthorized || beginRequest() else { throw CancellationError() }
        do {
            let content = try await load()
            captureDecision = true
            return content
        } catch {
            throw captureError(error, wasAuthorized: wasAuthorized)
        }
    }

    func captureAllScreens() async throws -> [CapturedScreen] {
        let content = try await loadForCapture(loadContent)

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == currentPID }

        let displaysByID = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) })
        let screens = NSScreen.screens

        guard !screens.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }

        var results: [CapturedScreen] = []

        for screen in screens {
            guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let scDisplay = displaysByID[displayID] else {
                continue
            }

            let scale = screen.backingScaleFactor
            let pixelWidth = max(1, Int((screen.frame.width * scale).rounded()))
            let pixelHeight = max(1, Int((screen.frame.height * scale).rounded()))

            let filter = SCContentFilter(
                display: scDisplay,
                excludingApplications: excludedApps,
                exceptingWindows: []
            )

            let config = SCStreamConfiguration()
            config.width = pixelWidth
            config.height = pixelHeight
            config.showsCursor = false
            config.capturesAudio = false
            config.scalesToFit = false
            if #available(macOS 14.0, *) {
                config.captureResolution = .best
            }

            do {
                let cgImage = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                results.append(CapturedScreen(
                    screen: screen,
                    displayID: displayID,
                    image: cgImage,
                    scaleFactor: scale
                ))
            } catch {
                throw captureError(error, wasAuthorized: true)
            }
        }

        guard !results.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }
        return results
    }
}

enum ClipboardHelper {
    static func copyImage(_ cgImage: CGImage, logicalSize: CGSize) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = logicalSize

        let nsImage = NSImage(size: logicalSize)
        nsImage.addRepresentation(rep)

        let item = NSPasteboardItem()
        if let pngData = rep.representation(using: .png, properties: [:]) {
            item.setData(pngData, forType: .png)
        }
        if let tiffData = nsImage.tiffRepresentation {
            item.setData(tiffData, forType: .tiff)
        }
        pasteboard.writeObjects([item])
    }

    static func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func readImageFromClipboard() -> NSImage? {
        let pasteboard = NSPasteboard.general
        if let data = pasteboard.data(forType: .png), let img = NSImage(data: data) {
            return img
        }
        if let data = pasteboard.data(forType: .tiff), let img = NSImage(data: data) {
            return img
        }
        if let objects = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let first = objects.first {
            return first
        }
        return nil
    }

    static func pngData(from cgImage: CGImage, logicalSize: CGSize) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = logicalSize
        return rep.representation(using: .png, properties: [:])
    }

    static func defaultFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "QuickSnip_\(formatter.string(from: Date())).png"
    }
}
