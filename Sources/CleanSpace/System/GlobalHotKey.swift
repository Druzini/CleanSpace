import AppKit
import Carbon.HIToolbox

/// The shortcut that opens the command bar. A few safe presets rather than a
/// free recorder: ⌘Space and ⌃Space usually belong to Spotlight and input sources.
enum HotKeyChoice: String, CaseIterable, Identifiable {
    case optionSpace, controlOptionSpace, commandShiftSpace
    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionSpace: "⌥Space"
        case .controlOptionSpace: "⌃⌥Space"
        case .commandShiftSpace: "⇧⌘Space"
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: UInt32(optionKey)
        case .controlOptionSpace: UInt32(controlKey | optionKey)
        case .commandShiftSpace: UInt32(cmdKey | shiftKey)
        }
    }

    static let key = "commandBar.hotkey"
    static var current: HotKeyChoice {
        get { AppEnvironment.defaults.string(forKey: key).flatMap(HotKeyChoice.init) ?? .optionSpace }
        set { AppEnvironment.defaults.set(newValue.rawValue, forKey: key) }
    }
}

/// A system-wide shortcut through Carbon's RegisterEventHotKey, which needs no
/// Accessibility or Input Monitoring permission.
@MainActor
final class GlobalHotKey {
    static let shared = GlobalHotKey()
    var action: () -> Void = {}
    private(set) var isRegistered = false
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Registers the shortcut; false if another app already owns it.
    @discardableResult
    func register(_ choice: HotKeyChoice) -> Bool {
        unregister()
        installHandlerOnce()
        let id = EventHotKeyID(signature: OSType(0x434C5350), id: 1)   // 'CLSP'
        let status = RegisterEventHotKey(UInt32(kVK_Space), choice.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        isRegistered = status == noErr
        if isRegistered {
            Log.app.info("command bar shortcut \(choice.label, privacy: .public) registered")
        } else {
            Log.app.error("command bar shortcut \(choice.label, privacy: .public) is taken (\(status))")
        }
        return isRegistered
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        isRegistered = false
    }

    private func installHandlerOnce() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { GlobalHotKey.shared.action() }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
