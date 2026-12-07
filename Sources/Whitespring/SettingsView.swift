// Configuració: the installation's address and signing in (or out), the shortcut, and opening at login.
import AppKit
import SwiftUI
import WhitespringKit

struct SettingsView: View {
  let model: AppModel
  @State private var address = ""
  @State private var token = ""
  @State private var needsToken = false
  @State private var working = false
  @State private var note: String?
  @State private var flow = SignInFlow()

  var body: some View {
    Form {
      if let ins = model.installation {
        Section {
          LabeledContent(L.address, value: ins.host)
          if let me = model.me { LabeledContent(L.signedInAs, value: "\(me.name) (\(me.email))") }
          Button(L.signOut) { Task { await model.signOut() } }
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
        Section {
          TextField(L.address, text: $address, prompt: Text("whitespring.example.com"))
            .textContentType(.URL)
            .onSubmit(signIn)
          Text(L.addressHelp).font(.caption).foregroundStyle(.secondary)
          Button(working ? L.signingIn : L.signIn, action: signIn)
            .keyboardShortcut(.defaultAction)
            .disabled(working || address.isEmpty)
        }
        if needsToken, let ins = Installation(typed: address) {
          Section(L.tokenTitle) {
            Text(L.tokenHelp).font(.caption).foregroundStyle(.secondary)
            Button(L.openApiSettings) { NSWorkspace.shared.open(ins.apiSettings) }
            SecureField(L.tokenField, text: $token)
            Button(L.tokenSave) {
              let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
              guard !t.isEmpty else { return }
              Task { await model.signIn(with: Credentials(installation: ins, kind: .personalToken, accessToken: t)); token = "" }
            }
            .disabled(token.isEmpty)
          }
        }
      }
      if let msg = note ?? model.message {
        Text(msg).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently)
      }
    }
    .formStyle(.grouped)
    .frame(width: 440)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func signIn() {
    guard let ins = Installation(typed: address) else { note = L.badAddress; return }
    working = true
    note = nil
    needsToken = false
    Task {
      defer { working = false }
      do {
        if let credentials = try await flow.run(ins, transport: model.transport) { await model.signIn(with: credentials) }
      }
      catch SignInError.oauthOff { needsToken = true }
      catch SignInError.denied { note = L.denied }
      catch SignInError.expired { note = L.expired }
      catch { note = L.unreachable }
    }
  }
}
