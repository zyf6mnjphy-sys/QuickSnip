import AppKit
import Carbon

struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultCapture = HotKeyCombo(keyCode: UInt32(kVK_F1), carbonModifiers: 0)
    static let defaultPin = HotKeyCombo(keyCode: UInt32(kVK_F3), carbonModifiers: 0)

    var displayString: String {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(HotKeyCombo.keyName(for: keyCode))
        return parts.joined()
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        return mods
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        let fKeys: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
            UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
            UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
            UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15), UInt32(kVK_F16),
            UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20)
        ]
        return fKeys.contains(keyCode)
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_Escape: return "Esc"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        default: return "Key(\(keyCode))"
        }
    }
}

final class AppSettings {
    static let shared = AppSettings()

    static let didChangeNotification = Notification.Name("QuickSnipSettingsDidChange")

    private let defaults = UserDefaults.standard
    private let captureHotKeyKey = "captureHotKey"
    private let pinHotKeyKey = "pinHotKey"
    private let showMagnifierKey = "showMagnifier"
    private let showToastKey = "showToast"
    private let highDPIOutputKey = "highDPIOutput"
    private let saveDirectoryKey = "saveDirectory"

    var captureHotKey: HotKeyCombo {
        get {
            if let data = defaults.data(forKey: captureHotKeyKey),
               let combo = try? JSONDecoder().decode(HotKeyCombo.self, from: data) {
                return combo
            }
            return .defaultCapture
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: captureHotKeyKey)
            }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    var pinHotKey: HotKeyCombo {
        get {
            if let data = defaults.data(forKey: pinHotKeyKey),
               let combo = try? JSONDecoder().decode(HotKeyCombo.self, from: data) {
                return combo
            }
            return .defaultPin
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: pinHotKeyKey)
            }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    var showMagnifier: Bool {
        get {
            if defaults.object(forKey: showMagnifierKey) == nil { return true }
            return defaults.bool(forKey: showMagnifierKey)
        }
        set {
            defaults.set(newValue, forKey: showMagnifierKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    var showToast: Bool {
        get {
            if defaults.object(forKey: showToastKey) == nil { return true }
            return defaults.bool(forKey: showToastKey)
        }
        set {
            defaults.set(newValue, forKey: showToastKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    var highDPIOutput: Bool {
        get {
            if defaults.object(forKey: highDPIOutputKey) == nil { return true }
            return defaults.bool(forKey: highDPIOutputKey)
        }
        set {
            defaults.set(newValue, forKey: highDPIOutputKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    var saveDirectory: URL {
        get {
            if let path = defaults.string(forKey: saveDirectoryKey),
               FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }
        set {
            defaults.set(newValue.path, forKey: saveDirectoryKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }
}

enum AnnotationTool: Equatable {
    case none
    case rect
    case ellipse
    case arrow
    case brush
    case mosaic
    case text
}

struct AnnotationItem {
    var tool: AnnotationTool
    var color: NSColor
    var lineWidth: CGFloat
    var startPoint: CGPoint
    var endPoint: CGPoint
    var points: [CGPoint] = []
    var text: String = ""
    var fontSize: CGFloat = 18
}
