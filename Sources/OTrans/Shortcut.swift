import Carbon.HIToolbox
import Foundation

struct Shortcut: Codable, Equatable {
    var key = "T"
    var command = true
    var shift = true
    var option = false
    var control = false

    static let codes: [String: UInt32] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7,
        "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15,
        "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22,
        "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "O": 31, "U": 32,
        "I": 34, "P": 35, "L": 37, "J": 38, "K": 40, "N": 45, "M": 46,
    ]
    var flags: UInt32 {
        UInt32(
            (command ? cmdKey : 0) | (shift ? shiftKey : 0) | (option ? optionKey : 0)
                | (control ? controlKey : 0))
    }
    var label: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key
    }
}

final class GlobalKey {
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var current: Shortcut?
    var action: (() -> Void)?

    init() {
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                    id.signature == 0x4F54_524E
                else { return OSStatus(eventNotHandledErr) }
                Unmanaged<GlobalKey>.fromOpaque(context).takeUnretainedValue().action?()
                return noErr
            }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func bind(_ shortcut: Shortcut) -> Bool {
        if shortcut == current { return true }
        guard let code = Shortcut.codes[shortcut.key], handler != nil,
            shortcut.command || shortcut.control || shortcut.option
        else { return false }
        var next: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4F54_524E, id: code + shortcut.flags)
        guard RegisterEventHotKey(code, shortcut.flags, id, GetApplicationEventTarget(), 0, &next) == noErr
        else { return false }
        if let registration { UnregisterEventHotKey(registration) }
        registration = next
        current = shortcut
        return true
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
