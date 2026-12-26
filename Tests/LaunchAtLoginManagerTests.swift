import Foundation
import ServiceManagement

// No calls to the user's SMAppService or LaunchAgents directory.
private final class FakeService: LoginService {
    enum Failure: Error { case rejected }
    var status = SMAppService.Status.notRegistered
    var nextStatus = SMAppService.Status.enabled
    var registrations = 0
    var removals = 0
    var reject = false
    var onUnregister: (() throws -> Void)?

    func register() throws {
        registrations += 1
        status = nextStatus
        if reject { throw Failure.rejected }
    }

    func unregister() throws {
        removals += 1
        try onUnregister?()
        if reject { throw Failure.rejected }
        status = .notRegistered
    }
}

@main
struct LaunchAtLoginManagerTests {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let agent = directory.appendingPathComponent("com.quicksnip.app.plist")
        let service = FakeService()
        let manager = LaunchAtLoginManager(service: service, directory: directory)
        func expect(_ command: String, _ expected: String) throws {
            let actual = try manager.runCommand(command)
            precondition(actual.rawValue == expected, "\(command) produced \(actual)")
        }

        try expect("status", "disabled")
        try expect("off", "disabled")
        precondition(service.removals == 0 && service.registrations == 0)
        try expect("on", "enabled")
        try expect("on", "enabled")
        precondition(service.registrations == 1)
        try expect("off", "disabled")
        precondition(service.removals == 1)

        service.nextStatus = .requiresApproval
        try expect("on", "approval")
        try expect("on", "approval")
        precondition(service.registrations == 2 && !FileManager.default.fileExists(atPath: agent.path))
        try expect("off", "disabled")

        service.reject = true
        service.nextStatus = .notRegistered
        do {
            _ = try manager.runCommand("on")
            fatalError("Registration failure was ignored")
        } catch FakeService.Failure.rejected {}
        precondition(!FileManager.default.fileExists(atPath: agent.path))
        service.nextStatus = .notFound
        try expect("on", "enabled")
        try expect("on", "enabled")
        precondition(service.registrations == 4 && FileManager.default.fileExists(atPath: agent.path))
        service.status = .requiresApproval
        service.reject = false
        try expect("status", "approval")
        try expect("off", "disabled")
        precondition(service.removals == 3 && !FileManager.default.fileExists(atPath: agent.path))

        let legacy: [String: Any] = [
            "Label": "com.quicksnip.app",
            "ProgramArguments": ["/Applications/QuickSnip.app/Contents/MacOS/QuickSnip"],
            "RunAtLoad": true, "KeepAlive": false
        ]
        let managed = try PropertyListSerialization.data(fromPropertyList: legacy, format: .xml, options: 0)
        try managed.write(to: agent)
        try expect("status", "enabled")
        try expect("on", "enabled")
        try expect("off", "disabled")
        precondition(!FileManager.default.fileExists(atPath: agent.path))

        func expectConflict(_ command: String) {
            do {
                _ = try manager.runCommand(command)
                fatalError("Unexpectedly accepted a foreign login item for \(command)")
            } catch {
                precondition((error as NSError).code == 3)
                precondition(error.localizedDescription.contains(agent.lastPathComponent))
            }
        }
        func verifyProtected() {
            let before = (service.registrations, service.removals)
            for state in [SMAppService.Status.notRegistered, .enabled, .requiresApproval] {
                service.status = state
                for command in ["status", "on", "off"] { expectConflict(command) }
                precondition(service.status == state && (service.registrations, service.removals) == before)
            }
        }
        let files = FileManager.default
        let invalid: [[String: Any]] = [
            ["Label": "com.example.other"], ["ProgramArguments": ["/other/QuickSnip"]],
            ["ProgramArguments": ["/Applications/QuickSnip.app/Contents/MacOS/QuickSnip", "--other"]],
            ["Program": "/other"], ["RunAtLoad": false], ["KeepAlive": true],
            ["RunAtLoad": 1], ["KeepAlive": 0]
        ]
        var foreign = [Data("invalid plist".utf8)]
        for change in invalid {
            let job = legacy.merging(change) { _, value in value }
            foreign.append(try PropertyListSerialization.data(fromPropertyList: job, format: .binary, options: 0))
        }
        for data in foreign {
            try data.write(to: agent)
            verifyProtected()
            let result = try Data(contentsOf: agent)
            precondition(result == data)
        }
        try files.removeItem(at: agent)
        try files.createDirectory(at: agent, withIntermediateDirectories: false)
        let sentinel = agent.appendingPathComponent("preserve")
        try managed.write(to: sentinel)
        verifyProtected()
        precondition(files.fileExists(atPath: sentinel.path))
        try files.removeItem(at: agent)
        let target = directory.appendingPathComponent("other.plist")
        try files.createSymbolicLink(at: agent, withDestinationURL: target)
        verifyProtected() // Dangling symlink.
        try managed.write(to: target)
        verifyProtected() // Symlink to a valid-looking plist.
        let destination = try files.destinationOfSymbolicLink(atPath: agent.path)
        precondition(destination == target.path)
        try files.removeItem(at: agent)
        try files.linkItem(at: target, to: agent)
        verifyProtected()
        try files.removeItem(at: agent)
        let preserved = try Data(contentsOf: target)
        precondition(preserved == managed)

        // A different job may arrive during the system service call.
        service.status = .enabled
        try managed.write(to: agent)
        service.onUnregister = { try foreign[0].write(to: agent, options: .atomic) }
        expectConflict("off")
        let replacement = try Data(contentsOf: agent)
        precondition(replacement == foreign[0])

        do {
            _ = try manager.runCommand("invalid")
            fatalError("Invalid command was accepted")
        } catch { precondition((error as NSError).code == 64) }
        print("QuickSnip login item tests passed.")
    }
}
