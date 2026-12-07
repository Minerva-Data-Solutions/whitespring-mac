// The global shortcut that opens «Apunta a la llista». Carbon's RegisterEventHotKey: no Accessibility permission and
// no dependency. Since macOS 15 a shortcut needs ⌘ or ⌃, so every choice here has ⌃.
// INICIAL (decision 02 named the KeyboardShortcuts package): a short list of choices instead of a recorder keeps the
// app without any third-party code.
import Carbon.HIToolbox
import Foundation

struct ShortcutChoice: Identifiable, Hashable {
  let id: String
  let label: String
  let keyCode: UInt32
  let modifiers: UInt32

  static let all: [ShortcutChoice] = [
    .init(id: "ctrl-opt-space", label: "⌃⌥Espai", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)),
    .init(id: "ctrl-opt-n", label: "⌃⌥N", keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(controlKey | optionKey)),
    .init(id: "ctrl-opt-w", label: "⌃⌥W", keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(controlKey | optionKey)),
    .init(id: "ctrl-shift-space", label: "⌃⇧Espai", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey)),
  ]
  static let fallback = all[0]
  static func with(id: String?) -> ShortcutChoice { all.first { $0.id == id } ?? fallback }
}

@MainActor
final class Hotkey {
  static let shared = Hotkey()
  private var ref: EventHotKeyRef?
  private var handler: EventHandlerRef?
  fileprivate var action: (() -> Void)?

  /// Registers `choice` (replacing the previous one); `action` runs on the main thread when it is pressed. False when
  /// another app already holds that combination.
  @discardableResult
  func register(_ choice: ShortcutChoice, action: @escaping () -> Void) -> Bool {
    self.action = action
    if handler == nil {
      var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { Hotkey.shared.action?() } }
        return noErr
      }, 1, &spec, nil, &handler)
    }
    if let ref { UnregisterEventHotKey(ref) }
    ref = nil
    let id = EventHotKeyID(signature: OSType(0x5753_4D43), id: 1) // 'WSMC'
    let status = RegisterEventHotKey(choice.keyCode, choice.modifiers, id, GetApplicationEventTarget(), 0, &ref)
    if status != noErr { ref = nil }
    return status == noErr
  }
}
