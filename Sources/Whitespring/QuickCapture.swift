// «Apunta a la llista»: a small floating field over whatever app is in front. Return adds the item to today's quick
// list and closes; Esc closes without adding.
import AppKit
import SwiftUI
import WhitespringKit

@MainActor
final class QuickCaptureController {
  private unowned let model: AppModel
  private var panel: NSPanel?
  private var current: UUID?

  init(model: AppModel) { self.model = model }

  func close() {
    current = nil
    panel?.close()
  }

  func show() {
    guard model.connected else { return }
    if let panel, panel.isVisible { // already open: keep what is typed
      NSApp.activate()
      panel.makeKeyAndOrderFront(nil)
      return
    }
    if panel == nil {
      let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 96), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
      p.titleVisibility = .hidden
      p.titlebarAppearsTransparent = true
      p.isFloatingPanel = true
      p.level = .floating
      p.hidesOnDeactivate = false
      p.isReleasedWhenClosed = false
      p.setAccessibilityTitle(L.quickTitle)
      panel = p
    }
    // Each opening has its own close: a submission from an earlier opening that ends late never closes this one.
    let opening = UUID()
    current = opening
    panel!.contentView = NSHostingView(rootView: QuickCaptureView(model: model) { [weak self] in
      guard let self, self.current == opening else { return }
      self.panel?.close()
    })
    panel!.center()
    NSApp.activate()
    panel!.makeKeyAndOrderFront(nil)
  }
}

struct QuickCaptureView: View {
  let model: AppModel
  let close: () -> Void
  @State private var text = ""
  @State private var added = false
  @State private var sending = false
  /// One key per text and day: sending the same item again after a lost answer adds it once.
  @State private var key = UUID().uuidString
  @State private var day = Format.civilDay(Date())
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      TextField(L.quickPlaceholder, text: $text)
        .disabled(sending) // what is shown is what is sent
        .textFieldStyle(.plain)
        .font(.title3)
        .focused($focused)
        .onChange(of: text) { key = UUID().uuidString; day = Format.civilDay(Date()) }
        .accessibilityLabel(L.quickTitle)
        .onSubmit {
          guard !sending else { return } // Return twice adds once
          sending = true
          Task {
            if await model.addQuickItem(text, day: day, key: key) {
              added = true
              try? await Task.sleep(for: .milliseconds(700))
              close()
            }
            else { sending = false; focused = true }
          }
        }
      Text(added ? L.quickAdded : (model.message ?? L.quickHint))
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityAddTraits(.updatesFrequently)
    }
    .padding(16)
    .frame(width: 460)
    .onAppear { focused = true }
    .onExitCommand { close() }
  }
}
