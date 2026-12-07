// The Whitespring installation the app talks to: one address, typed by the person the first time. Nothing about any
// particular company is built in.
import Foundation

public struct Installation: Codable, Sendable, Equatable {
  /// Scheme and host (and port), no trailing slash: e.g. `https://ops.example.com`.
  public let origin: URL

  /// Accepts what a person would type: `ops.example.com`, `https://ops.example.com/today`… Only https, except for a
  /// local address (an installation on this Mac, for development).
  public init?(typed: String) {
    var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }
    if !text.contains("://") { text = "https://" + text }
    guard let url = URL(string: text), let host = url.host(), !host.isEmpty, let scheme = url.scheme?.lowercased() else { return nil }
    let local = ["localhost", "127.0.0.1", "::1"].contains(host.lowercased())
    guard scheme == "https" || (scheme == "http" && local) else { return nil }
    var c = URLComponents()
    c.scheme = scheme
    c.host = host
    c.port = url.port
    guard let origin = c.url else { return nil }
    self.origin = origin
  }

  public var api: URL { origin.appending(path: "api/v1") }
  /// The Mac app's OAuth client: every installation serves it at this address (server: /oauth/clients/mac).
  public var clientId: String { origin.appending(path: "oauth/clients/mac").absoluteString }
  /// Where the app asks for access: the JSON API as a resource of its own.
  public var resource: String { api.absoluteString }
  /// What «Obre Whitespring» opens.
  public var today: URL { origin.appending(path: "today") }
  /// Settings → API, where a personal token is created (the fallback when OAuth is off).
  public var apiSettings: URL {
    var c = URLComponents(url: origin.appending(path: "settings"), resolvingAgainstBaseURL: false)!
    c.queryItems = [URLQueryItem(name: "tab", value: "api")]
    return c.url!
  }

  public var host: String { origin.host() ?? origin.absoluteString }
}
