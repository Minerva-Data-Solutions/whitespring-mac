// Signing in with the installation's own OAuth server (MCP_OAUTH=on): authorization code with PKCE (S256), the app's
// private-use scheme as redirect (RFC 8252 §7.1) and the JSON API as the resource. The server knows this app as the
// client every installation serves at /oauth/clients/mac.
import CryptoKit
import Foundation

public enum OAuth {
  public static let callbackScheme = "app.whitespring.desktop"
  public static let redirectURI = "app.whitespring.desktop:/oauth"

  /// A fresh verifier and its S256 challenge (RFC 7636).
  public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String = randomToken()) {
      self.verifier = verifier
      challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }
  }

  /// 32 random bytes, base64url (43 characters).
  public static func randomToken() -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max) }
    return Data(bytes).base64URL
  }

  /// Where the installation's OAuth endpoints are (RFC 8414). Nil when OAuth is off there (the server answers 404).
  public struct Endpoints: Codable, Sendable, Equatable {
    public let issuer: String
    public let authorizationEndpoint: URL
    public let tokenEndpoint: URL
    public let revocationEndpoint: URL?

    enum CodingKeys: String, CodingKey {
      case issuer
      case authorizationEndpoint = "authorization_endpoint"
      case tokenEndpoint = "token_endpoint"
      case revocationEndpoint = "revocation_endpoint"
    }
  }

  public static func discover(_ installation: Installation, transport: Transport) async throws -> Endpoints? {
    let url = installation.origin.appending(path: ".well-known/oauth-authorization-server")
    let (data, http) = try await transport.send(URLRequest(url: url))
    if http.statusCode == 404 { return nil }
    guard http.statusCode == 200 else { throw SignInError.server("http_\(http.statusCode)") }
    let endpoints = try JSONDecoder().decode(Endpoints.self, from: data)
    // The issuer must be the installation itself (RFC 8414 §3.3): never follow endpoints somewhere else.
    guard endpoints.issuer.trimmingSuffix("/") == installation.origin.absoluteString.trimmingSuffix("/") else { throw SignInError.server("issuer_mismatch") }
    return endpoints
  }

  /// The page the person signs in on.
  public static func authorizationURL(_ endpoints: Endpoints, installation: Installation, pkce: PKCE, state: String) -> URL {
    var c = URLComponents(url: endpoints.authorizationEndpoint, resolvingAgainstBaseURL: false)!
    c.queryItems = [
      .init(name: "response_type", value: "code"),
      .init(name: "client_id", value: installation.clientId),
      .init(name: "redirect_uri", value: redirectURI),
      .init(name: "code_challenge", value: pkce.challenge),
      .init(name: "code_challenge_method", value: "S256"),
      .init(name: "resource", value: installation.resource),
      .init(name: "scope", value: "write"),
      .init(name: "state", value: state),
    ]
    return c.url!
  }

  /// The code from the redirect, after checking it is our redirect, answers our request (`state`) and comes from our
  /// installation (`iss`, RFC 9207, which Whitespring always sends). A parameter given twice is refused.
  public static func code(from callback: URL, state: String, issuer: String) throws -> String {
    guard let c = URLComponents(url: callback, resolvingAgainstBaseURL: false), c.scheme == callbackScheme, c.host == nil,
          c.path == "/oauth" else { throw SignInError.server("bad_redirect") }
    let items = c.queryItems ?? []
    guard Set(items.map(\.name)).count == items.count else { throw SignInError.server("bad_redirect") }
    let value = { (name: String) in items.first { $0.name == name }?.value }
    guard value("state") == state else { throw SignInError.server("state_mismatch") }
    guard let iss = value("iss"), iss.trimmingSuffix("/") == issuer.trimmingSuffix("/") else { throw SignInError.server("issuer_mismatch") }
    if let error = value("error") { throw error == "access_denied" ? SignInError.denied : SignInError.server(error) }
    guard let code = value("code"), !code.isEmpty else { throw SignInError.server("no_code") }
    return code
  }

  /// The token endpoint's answer.
  public struct TokenResponse: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
      case accessToken = "access_token"
      case refreshToken = "refresh_token"
      case expiresIn = "expires_in"
    }
  }

  public static func exchange(code: String, pkce: PKCE, endpoints: Endpoints, installation: Installation, transport: Transport) async throws -> TokenResponse {
    try await tokenRequest(endpoints, transport: transport, form: [
      "grant_type": "authorization_code", "code": code, "code_verifier": pkce.verifier, "redirect_uri": redirectURI,
      "client_id": installation.clientId, "resource": installation.resource,
    ])
  }

  public static func refresh(_ refreshToken: String, endpoints: Endpoints, installation: Installation, transport: Transport) async throws -> TokenResponse {
    try await tokenRequest(endpoints, transport: transport, form: [
      "grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": installation.clientId, "resource": installation.resource,
    ])
  }

  /// RFC 7009: revoking the refresh token ends the whole connection on the server. Best effort.
  public static func revoke(_ token: String, endpoints: Endpoints, installation: Installation, transport: Transport) async {
    guard let url = endpoints.revocationEndpoint else { return }
    _ = try? await transport.send(formRequest(url, ["token": token, "client_id": installation.clientId]))
  }

  static func tokenRequest(_ endpoints: Endpoints, transport: Transport, form: [String: String]) async throws -> TokenResponse {
    let (data, http) = try await transport.send(formRequest(endpoints.tokenEndpoint, form))
    guard http.statusCode == 200 else {
      let error = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] ?? "http_\(http.statusCode)"
      throw error == "invalid_grant" ? SignInError.expired : SignInError.server(error)
    }
    return try JSONDecoder().decode(TokenResponse.self, from: data)
  }

  static func formRequest(_ url: URL, _ form: [String: String]) -> URLRequest {
    var r = URLRequest(url: url)
    r.httpMethod = "POST"
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    var c = URLComponents()
    c.queryItems = form.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    // `+` must not stay literal in a form body (it would read as a space).
    r.httpBody = (c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
    return r
  }
}

public enum SignInError: Error, Equatable, Sendable {
  /// The installation has no OAuth (MCP_OAUTH off): use a personal token instead.
  case oauthOff
  /// The person said no on the consent page.
  case denied
  /// The connection was revoked or expired: sign in again.
  case expired
  case server(String)
}

extension Data {
  var base64URL: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}

extension String {
  func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
