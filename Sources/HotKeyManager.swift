import AppKit
import Carbon

final class HotKeyManager {
    static let shared = HotKeyManager()

    var onCaptureTriggered: (() -> Void)?
    var onPinTriggered: (() -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var captureHotKeyRef: EventHotKeyRef?
    private var pinHotKeyRef: EventHotKeyRef?
    private var isPaused = false

    private let signature: OSType = 0x51534E50 // 'QSNP'
    private let captureID: UInt32 = 1
    private let pinID: UInt32 = 2

    private init() {
        installEventHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let event = event, let userData = userData else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr && hotKeyID.signature == manager.signature {
                DispatchQueue.main.async {
                    manager.handleHotKey(id: hotKeyID.id)
                }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func handleHotKey(id: UInt32) {
        guard !isPaused else { return }
        switch id {
        case captureID:
            onCaptureTriggered?()
        case pinID:
            onPinTriggered?()
        default:
            break
        }
    }

    @discardableResult
    func registerFromSettings() -> (captureOK: Bool, pinOK: Bool) {
        unregisterAll()
        guard !isPaused else { return (true, true) }

        let settings = AppSettings.shared
        let captureOK = register(combo: settings.captureHotKey, id: captureID, ref: &captureHotKeyRef)
        let pinOK = register(combo: settings.pinHotKey, id: pinID, ref: &pinHotKeyRef)
        return (captureOK, pinOK)
    }

    private func register(combo: HotKeyCombo, id: UInt32, ref: inout EventHotKeyRef?) -> Bool {
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        if status == noErr {
            ref = newRef
            return true
        }
        ref = nil
        return false
    }

    func unregisterAll() {
        if let ref = captureHotKeyRef {
            UnregisterEventHotKey(ref)
            captureHotKeyRef = nil
        }
        if let ref = pinHotKeyRef {
            UnregisterEventHotKey(ref)
            pinHotKeyRef = nil
        }
    }

    func pause() {
        isPaused = true
        unregisterAll()
    }

    func resume() {
        isPaused = false
        registerFromSettings()
    }
}
