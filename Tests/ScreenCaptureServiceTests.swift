import Foundation
import ScreenCaptureKit

/// Compile with ScreenCaptureService.swift only. No NSApplication or live capture APIs.
@main
@MainActor
struct ScreenCaptureServiceTests {
    private static func expectFailure(_ service: ScreenCaptureService, permission: Bool) async {
        do {
            _ = try await service.captureAllScreens()
            fatalError("Unexpected capture")
        } catch ScreenCaptureError.permissionDenied {
            precondition(permission, "Misclassified a capture failure as a permission failure")
        } catch ScreenCaptureError.captureFailed {
            precondition(!permission, "Did not identify a permission failure")
        } catch {
            fatalError("Unexpected error: \(error)")
        }
    }

    static func main() async {
        var granted = false
        var requests = 0
        var loads = 0
        var now: TimeInterval = 10
        var failure: SCStreamError.Code = .userDeclined
        let service = ScreenCaptureService(
            preflight: { granted },
            request: { requests += 1; return false },
            uptime: { now },
            loadContent: {
                loads += 1
                throw SCStreamError(failure)
            }
        )

        let alreadyAllowed = ScreenCaptureService(
            preflight: { true },
            request: { fatalError("Already authorized") },
            loadContent: { throw SCStreamError(.internalError) }
        )
        alreadyAllowed.requestAuthorization()
        precondition(alreadyAllowed.access == .granted)
        await expectFailure(alreadyAllowed, permission: false)

        for _ in 0..<3 {
            precondition(service.access == .needsRequest)
        }
        precondition(requests == 0 && loads == 0)

        // A user-triggered first screenshot reaches ScreenCaptureKit exactly once.
        await expectFailure(service, permission: true)
        precondition(requests == 0 && loads == 1)
        precondition(service.access == .needsSettings)
        do {
            _ = try await service.captureAllScreens()
            fatalError("Rapid repeated capture was not debounced")
        } catch is CancellationError {} catch { fatalError("Unexpected error: \(error)") }
        precondition(!service.requestAuthorization())
        now += 2
        precondition(service.requestAuthorization())
        precondition(!service.requestAuthorization())
        for _ in 0..<10 { precondition(service.access == .needsSettings) }
        precondition(requests == 1 && loads == 1)
        now += 2
        precondition(service.requestAuthorization())
        precondition(requests == 2 && loads == 1)

        // A grant can be usable even while this process's preflight is stale.
        now += 2
        let content = try! await service.loadForCapture { "simulated displays" }
        precondition(content == "simulated displays" && service.access == .granted)
        precondition(!service.requestAuthorization())

        granted = true
        precondition(service.access == .granted)
        service.requestAuthorization()
        failure = .internalError
        await expectFailure(service, permission: false)
        failure = .userDeclined
        await expectFailure(service, permission: true)
        precondition(requests == 2 && loads == 3)
        precondition(service.access == .needsSettings, "Stale true preflight masked a real denial")

        granted = false
        precondition(service.access == .needsSettings)
        now += 2
        await expectFailure(service, permission: true)
        precondition(requests == 2 && loads == 4)

        let accepted = ScreenCaptureService(
            preflight: { granted },
            request: { granted = true; requests += 1; return true },
            loadContent: {
                granted = false
                throw SCStreamError(.internalError)
            }
        )
        accepted.requestAuthorization()
        precondition(accepted.access == .granted)
        await expectFailure(accepted, permission: true)
        precondition(accepted.access == .needsSettings && requests == 3)
        print("QuickSnip permission and capture error tests passed.")
    }
}
