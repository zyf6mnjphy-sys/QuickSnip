import Darwin
import Foundation
import ServiceManagement

protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

final class LaunchAtLoginManager {
    enum Status: String { case enabled, disabled, approval }

    static let shared = LaunchAtLoginManager(
        service: SMAppService.mainApp,
        directory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
    )
    static let didChangeNotification = Notification.Name("QuickSnipLaunchAtLoginDidChange")
    static let externalChange = Notification.Name("com.quicksnip.app.loginItemChanged")

    private let agentLabel = "com.quicksnip.app"
    private let service: LoginService
    private let launchAgentURL: URL

    init(service: LoginService, directory: URL) {
        self.service = service
        self.launchAgentURL = directory.appendingPathComponent("\(agentLabel).plist")
    }

    private var executablePath: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    // Both versions of our fallback write exactly these four keys. Never follow
    // links or assume a job is ours just because it has the same filename.
    private func hasManagedAgent() throws -> Bool {
        let conflict = NSError(domain: agentLabel, code: 3, userInfo: [
            NSLocalizedDescriptionKey: "无法确认同名登录项 com.quicksnip.app.plist 属于 QuickSnip，已保留原文件"
        ])
        let fd = open(launchAgentURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return false }
            throw conflict
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        let legacyPath = "/Applications/QuickSnip.app/Contents/MacOS/QuickSnip"
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= 65536,
              let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size,
              let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              job.count == 4, job["Label"] as? String == agentLabel,
              let args = job["ProgramArguments"] as? [String], args == [executablePath] || args == [legacyPath],
              let run = job["RunAtLoad"] as? NSNumber, CFGetTypeID(run) == CFBooleanGetTypeID(), run.boolValue,
              let keep = job["KeepAlive"] as? NSNumber, CFGetTypeID(keep) == CFBooleanGetTypeID(), !keep.boolValue
        else { throw conflict }
        return true
    }

    private func checkedStatus() throws -> Status {
        let hasAgent = try hasManagedAgent()
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .approval
        default: return hasAgent ? .enabled : .disabled
        }
    }

    var isEnabled: Bool { (try? checkedStatus()) == .enabled }

    var statusDescription: String? {
        do {
            return try checkedStatus() == .approval ? "需在「系统设置 → 通用 → 登录项」中允许 QuickSnip" : nil
        } catch { return error.localizedDescription }
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Result<Void, Error> {
        defer { NotificationCenter.default.post(name: Self.didChangeNotification, object: nil) }
        return Result {
            let current = try checkedStatus()
            if enabled {
                // A pending system item must be approved by the user. Do not
                // register a second item or create an agent to bypass approval.
                guard current == .disabled else { return }
                do {
                    try service.register()
                } catch {
                    if try checkedStatus() != .disabled { return }
                    guard service.status == .notFound else { throw error }
                    try installLaunchAgent()
                }
                guard try checkedStatus() != .disabled else {
                    throw NSError(domain: agentLabel, code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "系统未启用 QuickSnip 登录项"])
                }
            } else {
                // Older builds could leave a fallback plist alongside a pending item.
                var serviceError: Error?
                if service.status == .enabled || service.status == .requiresApproval {
                    do { try service.unregister() } catch { serviceError = error }
                }
                // Recheck after unregistering. unlink cannot remove a directory tree.
                if try hasManagedAgent(), unlink(launchAgentURL.path) != 0, errno != ENOENT {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                guard try checkedStatus() == .disabled else {
                    throw serviceError ?? NSError(domain: agentLabel, code: 2,
                                                  userInfo: [NSLocalizedDescriptionKey: "系统未关闭 QuickSnip 登录项"])
                }
            }
        }
    }

    func runCommand(_ operation: String) throws -> Status {
        switch operation {
        case "status": return try checkedStatus()
        case "on", "off": try setEnabled(operation == "on").get()
        default:
            throw NSError(domain: agentLabel, code: 64,
                          userInfo: [NSLocalizedDescriptionKey: "Usage: QuickSnip --login-item status|on|off"])
        }
        return try checkedStatus()
    }

    private func installLaunchAgent() throws {
        let dir = launchAgentURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: launchAgentURL, options: .withoutOverwriting)
    }
}
