import Carbon.HIToolbox

/// Escape as a system hotkey, registered only while `isActive`.
/// RegisterEventHotKey needs no permission and delivers only this one key; other apps get Escape back once it is unregistered.
@MainActor
final class EscapeKey {
    private let action: () -> Void
    private var hotKey: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            guard let data else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<EscapeKey>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { key.action() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive {
                let id = EventHotKeyID(signature: OSType(0x594D_4943), id: 1) // "YMIC"
                RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &hotKey)
            } else if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
        }
    }
}
