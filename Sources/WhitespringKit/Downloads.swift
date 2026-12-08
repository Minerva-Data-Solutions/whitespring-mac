// Where a file the window downloads is saved: the Downloads folder, under the name the server suggests, like a browser.
import Foundation

public enum Downloads {
  /// `factura.pdf`, or `factura 2.pdf` if that one exists. Only the name the server suggests is used, never a path.
  public static func freeName(in folder: URL, for suggested: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
    let name = (suggested as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
    let safe = name.isEmpty || name.hasPrefix(".") || name == "/" ? "download" : name
    let base = (safe as NSString).deletingPathExtension
    let ext = (safe as NSString).pathExtension
    var candidate = folder.appending(path: safe)
    var n = 2
    while exists(candidate) {
      candidate = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
      n += 1
    }
    return candidate
  }
}
