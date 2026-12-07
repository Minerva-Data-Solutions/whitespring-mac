// What the menu bar shows. The time comes from the server's clock: the app only paints the instant the server gave.
import Foundation

public enum Format {
  /// Elapsed time as `h:mm` (`0:05`, `1:15`, `12:03`), measured on the server's clock: `serverNow` was the server's
  /// time when the app read it at `readAt`; `now` is the Mac's clock.
  public static func elapsed(since start: Date, serverNow: Date, readAt: Date, now: Date) -> String {
    let serverTime = serverNow.addingTimeInterval(now.timeIntervalSince(readAt))
    let minutes = max(0, Int(serverTime.timeIntervalSince(start) / 60))
    return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
  }

  /// A title short enough for the menu bar: at most `limit` characters, with an ellipsis.
  public static func short(_ title: String, limit: Int = 22) -> String {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.count <= limit ? t : String(t.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
  }

  /// The civil day (YYYY-MM-DD) in the Mac's time zone: the day a quick-list item is for.
  public static func civilDay(_ date: Date, timeZone: TimeZone = .current) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    let c = cal.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }
}
