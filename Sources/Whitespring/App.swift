// Whitespring for Mac: a window with the installation's web app (the whole of Whitespring, in the Dock and ⌘Tab), and
// in the menu bar the timer, what's next and a shortcut to note things down.
import AppKit
import SwiftUI
import WhitespringKit

@main
struct WhitespringApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate

  var body: some Scene {
    MenuBarExtra {
      MenuContent(model: delegate.model)
    } label: {
      BarLabel(model: delegate.model)
    }
    .menuBarExtraStyle(.menu)
    .commands { WindowCommands(model: delegate.model) }
  }
}

/// The app menu's Configuració, and a browser's Visualització: back, forward, reload, home and zoom.
struct WindowCommands: Commands {
  let model: AppModel

  var body: some Commands {
    CommandGroup(replacing: .appSettings) {
      Button(L.settings) { model.settings.show() }.keyboardShortcut(",")
    }
    CommandGroup(before: .toolbar) {
      Button(L.back) { model.web.webView.goBack() }.keyboardShortcut("[")
      Button(L.forward) { model.web.webView.goForward() }.keyboardShortcut("]")
      Button(L.reload) { model.web.reload() }.keyboardShortcut("r")
      Button(L.home) { model.web.goHome() }.keyboardShortcut("h", modifiers: [.command, .shift])
      Divider()
      Button(L.zoomIn) { model.web.webView.pageZoom = min(model.web.webView.pageZoom + 0.1, 3) }.keyboardShortcut("+")
      Button(L.zoomOut) { model.web.webView.pageZoom = max(model.web.webView.pageZoom - 0.1, 0.5) }.keyboardShortcut("-")
      Button(L.zoomReset) { model.web.webView.pageZoom = 1 }.keyboardShortcut("0")
      Divider()
    }
    CommandGroup(after: .windowArrangement) {
      Button(L.appName) { model.openWindow() }.keyboardShortcut("1")
    }
  }
}

/// Clicking the Dock icon brings the window back; closing the window leaves the menu bar running.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = AppModel()

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    model.openWindow() // even when Configuració or a preview is the window still open
    return false
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The menu bar item: an icon, and the running task with its time. The time is `h:mm`, refreshed with each read of
/// the server (every 30 s): a live seconds counter in the menu bar costs CPU (research 02).
struct BarLabel: View {
  let model: AppModel

  var body: some View {
    if let title = model.barTitle {
      if model.offline {
        Label(title, systemImage: "wifi.slash")
          .labelStyle(.titleAndIcon)
          .accessibilityLabel("\(L.appName): \(L.running), \(title)")
      }
      else {
        Label { Text(title) } icon: { Image(nsImage: BrandMark.menuBarIcon) }
          .labelStyle(.titleAndIcon)
          .accessibilityLabel("\(L.appName): \(L.running), \(title)")
      }
    }
    else if model.offline {
      Image(systemName: "wifi.slash")
        .accessibilityLabel("\(L.appName): \(L.offline)")
    }
    else {
      Image(nsImage: BrandMark.menuBarIcon)
        .accessibilityLabel(L.appName)
    }
  }
}

struct MenuContent: View {
  let model: AppModel

  var body: some View {
    if model.installation == nil {
      Button(L.signedOut) { model.openWindow() }
    }
    else if !model.connected {
      Button(model.connecting ? L.connecting : L.connectMenuBar) { model.connect() }.disabled(model.connecting)
      if let msg = model.message { Text(msg) }
      Divider()
      Button(L.openWeb) { model.openWindow() }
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
      Button(L.openWeb) { model.openWindow() }
      Button(L.refresh) { model.refreshSoon() }
    }
    Divider()
    Button(L.settings) { openSettings() }.keyboardShortcut(",")
    Button(L.quit) { NSApp.terminate(nil) }.keyboardShortcut("q")
  }

  private func openSettings() { model.settings.show() }
}
