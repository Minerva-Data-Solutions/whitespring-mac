// «Apunta a la llista»: a small floating field over whatever app is in front. Return adds the item to today's quick
// list and closes; Esc closes without adding.
import AppKit
import SwiftUI

@MainActor
final class QuickCaptureController {
  private unowned let model: AppModel
  private var panel: NSPanel?

  init(model: AppModel) { self.model = model }

  func show() {
    guard model.signedIn else { return }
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
    panel!.contentView = NSHostingView(rootView: QuickCaptureView(model: model) { [weak self] in self?.panel?.close() })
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
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      TextField(L.quickPlaceholder, text: $text)
        .textFieldStyle(.plain)
        .font(.title3)
        .focused($focused)
        .accessibilityLabel(L.quickTitle)
        .onSubmit {
          guard !sending else { return } // Return twice adds once
          sending = true
          Task {
            if await model.addQuickItem(text) {
              added = true
              try? await Task.sleep(for: .milliseconds(700))
              close()
            }
            else { sending = false }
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
