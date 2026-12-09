// Configuració: the installation, the menu bar's access to it, signing out, the shortcut and opening at login.
import AppKit
import SwiftUI
import WhitespringKit

/// The settings window (⌘, and the menu bar's «Configuració…»).
@MainActor
final class SettingsWindow {
  private unowned let model: AppModel
  private var window: NSWindow?

  init(model: AppModel) { self.model = model }

  func show() {
    if window == nil {
      let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
      w.title = L.settingsTitle
      w.styleMask = [.titled, .closable]
      w.isReleasedWhenClosed = false
      w.center()
      window = w
    }
    NSApp.activate()
    window!.makeKeyAndOrderFront(nil)
  }
}

struct SettingsView: View {
  let model: AppModel
  @State private var token = ""

  var body: some View {
    Form {
      if let ins = model.installation {
        Section {
          LabeledContent(L.address, value: ins.host)
          if let me = model.me { LabeledContent(L.signedInAs, value: "\(me.name) (\(me.email))") }
          LabeledContent(L.menuBar, value: model.connected ? L.menuBarOn : L.menuBarOff)
          if !model.connected && !model.oauthOff {
            Button(model.connecting ? L.connecting : L.connectMenuBar) { model.connect() }.disabled(model.connecting)
          }
          Button(L.signOut) { Task { await model.signOut() } }
          Text(L.signOutHelp).font(.caption).foregroundStyle(.secondary)
        }
        if model.oauthOff && !model.connected {
          Section(L.tokenTitle) {
            Text(L.tokenHelp).font(.caption).foregroundStyle(.secondary)
            Button(L.openApiSettings) { model.web.webView.load(URLRequest(url: ins.apiSettings)); model.openWindow() }
            SecureField(L.tokenField, text: $token)
            Button(L.tokenSave) {
              let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !t.isEmpty else { return }
              Task { await model.signIn(withToken: t); token = "" }
            }
            .disabled(token.isEmpty)
          }
        }
        Section {
          Picker(L.shortcut, selection: Binding(get: { model.shortcut }, set: { model.shortcut = $0 })) {
            ForEach(ShortcutChoice.all) { Text($0.label).tag($0) }
          }
          Toggle(L.launchAtLogin, isOn: Binding(get: { model.launchAtLogin }, set: { model.launchAtLogin = $0 }))
          if model.launchNeedsApproval { Text(L.launchNeedsApproval).font(.caption).foregroundStyle(.secondary) }
        }
      }
      else {
        Text(L.chooseFirst).foregroundStyle(.secondary)
        Button(L.openWeb) { model.openWindow() }
      }
      if let msg = model.message {
        Text(msg).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently)
      }
    }
    .onChange(of: model.installation) { token = "" } // a token typed for one installation never goes to another
    .formStyle(.grouped)
    .frame(width: 440)
    .fixedSize(horizontal: false, vertical: true)
  }
}
