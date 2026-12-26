import AppKit

// Read-only preflight in a fresh process. Never initialize the app or prompt here.
if CommandLine.arguments.dropFirst().first == "--permission-status" {
    let status = CGPreflightScreenCaptureAccess() ? "granted" : "missing"
    FileHandle.standardOutput.write(Data("\(status)\n".utf8))
    exit(EXIT_SUCCESS)
}

// ToolHub must be able to query and change this app's own login item even
// while the GUI is running. Leave before AppKit, hotkeys and singleton checks.
if CommandLine.arguments.dropFirst().first == "--login-item" {
    let operation = CommandLine.arguments.count == 3 ? CommandLine.arguments[2] : ""
    do {
        let result = try LaunchAtLoginManager.shared.runCommand(operation)
        if operation != "status" {
            DistributedNotificationCenter.default().postNotificationName(
                LaunchAtLoginManager.externalChange, object: nil, userInfo: nil, deliverImmediately: true
            )
        }
        FileHandle.standardOutput.write(Data("\(result.rawValue)\n".utf8))
        exit(EXIT_SUCCESS)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(EXIT_FAILURE)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
