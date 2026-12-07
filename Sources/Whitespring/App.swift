// Whitespring for Mac: lives in the menu bar (no Dock icon, LSUIElement), as a native menu: the timer, what's next, a
// shortcut to note things down, and the way to the web app. Everything else stays on the web.
import AppKit
import SwiftUI
import WhitespringKit

@main
struct WhitespringApp: App {
  @State private var model = AppModel()

  var body: some Scene {
    MenuBarExtra {
      MenuContent(model: model)
    } label: {
      BarLabel(model: model)
    }
    .menuBarExtraStyle(.menu)

    Window(L.settings.replacingOccurrences(of: "…", with: ""), id: "settings") {
      SettingsView(model: model)
    }
    .windowResizability(.contentSize)
    .windowStyle(.titleBar)
  }
}

/// The menu bar item: an icon, and the running task with its time. The time is `h:mm`, refreshed with each read of
/// the server (every 30 s): a live seconds counter in the menu bar costs CPU (research 02).
struct BarLabel: View {
  let model: AppModel

  var body: some View {
    if let title = model.barTitle {
      Label(title, systemImage: model.offline ? "wifi.slash" : "timer")
        .labelStyle(.titleAndIcon)
        .accessibilityLabel("\(L.appName): \(L.running), \(title)")
    }
    else {
      Image(systemName: model.offline ? "wifi.slash" : (model.signedIn ? "checklist" : "person.crop.circle.badge.questionmark"))
        .accessibilityLabel(model.offline ? "\(L.appName): \(L.offline)" : L.appName)
    }
  }
}

struct MenuContent: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    if !model.signedIn {
      Button(L.signedOut) { openSettings() }
    }
    else {
      if model.offline {
        Text(L.offline)
        Text(L.offlineHelp)
        Divider()
      }
      if let c = model.running {
        Text("\(c.taskTitle ?? L.running) · \(model.runningElapsed ?? "")")
        if let p = c.projectName { Text(p) }
        Button(L.stop) { model.stop() }.disabled(model.offline || model.busy)
        Menu(L.switchTask) {
          ForEach(model.candidates) { t in Button("\(t.title) · \(t.projectName)") { model.start(t) } }
        }
        .disabled(model.offline || model.busy || model.candidates.isEmpty)
      }
      else {
        Text(L.noTimer)
        if let s = model.next?.task {
          Button("\(L.startSuggested): \(s.title)") { model.start(s) }.disabled(model.offline || model.busy)
        }
        else {
          Text(L.nothingSuggested)
        }
        if model.candidates.count > 1 {
          Menu(L.startOther) {
            ForEach(model.candidates) { t in Button("\(t.title) · \(t.projectName)") { model.start(t) } }
          }
          .disabled(model.offline || model.busy)
        }
      }
      if let msg = model.message {
        Divider()
        Text(msg)
      }
      Divider()
      Button("\(L.quickAdd)  \(model.shortcut.label)") { model.capture.show() }.disabled(model.offline)
      Button(L.openWeb) { model.openWeb() }
      Button(L.refresh) { model.refreshSoon() }
    }
    Divider()
    Button(L.settings) { openSettings() }.keyboardShortcut(",")
    Button(L.quit) { NSApp.terminate(nil) }.keyboardShortcut("q")
  }

  private func openSettings() {
    openWindow(id: "settings")
    NSApp.activate()
  }
}
