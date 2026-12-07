// Who the app is signed in as, and the token it sends. The only thing the app keeps on the Mac is this (in the
// Keychain); everything else is read from the server each time.
import Foundation

/// What is stored: the installation and how the app proves who it is there.
public struct Credentials: Codable, Sendable, Equatable {
  public enum Kind: String, Codable, Sendable { case oauth, personalToken }

  public let installation: Installation
  public let kind: Kind
  public var accessToken: String
  public var refreshToken: String?
  /// When the access token stops working; nil for a personal token (the server decides).
  public var expiresAt: Date?

  public init(installation: Installation, kind: Kind, accessToken: String, refreshToken: String? = nil, expiresAt: Date? = nil) {
    self.installation = installation
    self.kind = kind
    self.accessToken = accessToken
    self.refreshToken = refreshToken
    self.expiresAt = expiresAt
  }
}

/// Where credentials live between launches (the Keychain in the app; memory in tests).
public protocol SecretStore: Sendable {
  func load() -> Credentials?
  func save(_ credentials: Credentials) throws
  func delete()
}

/// Hands out a valid access token, renewing it when it is about to expire. One renewal at a time, ever: the server
/// rotates refresh tokens and revokes the whole connection if an old one is used twice, so two renewals racing (a
/// poll and a click, or a Mac waking up) would sign the person out.
public actor Session {
  private let store: SecretStore
  private let transport: Transport
  private var credentials: Credentials?
  private var renewal: Task<Credentials, Error>?
  private var endpoints: OAuth.Endpoints?
  private let now: @Sendable () -> Date

  public init(store: SecretStore, transport: Transport, now: @escaping @Sendable () -> Date = Date.init) {
    self.store = store
    self.transport = transport
    self.now = now
    credentials = store.load()
  }

  public var installation: Installation? { credentials?.installation }
  public var isSignedIn: Bool { credentials != nil }

  public func signIn(_ new: Credentials) throws {
    try store.save(new)
    credentials = new
    endpoints = nil
  }

  /// Ends the connection on the server (OAuth) and forgets it here.
  public func signOut() async {
    if let c = credentials, c.kind == .oauth, let refresh = c.refreshToken, let ep = try? await endpointsFor(c.installation) {
      await OAuth.revoke(refresh, endpoints: ep, installation: c.installation, transport: transport)
    }
    forget()
  }

  /// Forgets the connection here, when the server no longer accepts it: the next launch asks to sign in again.
  public func forget() {
    renewal?.cancel()
    renewal = nil
    credentials = nil
    store.delete()
  }

  /// A token to send now. Renews an OAuth token in its last minute (or when `force`, after a 401).
  public func accessToken(force: Bool = false) async throws -> String {
    guard let c = credentials else { throw APIError.signedOut }
    guard c.kind == .oauth else {
      if force { forget(); throw APIError.signedOut } // a personal token the server refused: revoked or expired
      return c.accessToken
    }
    if !force, let exp = c.expiresAt, exp.timeIntervalSince(now()) > 60 { return c.accessToken }
    return try await renew(c).accessToken
  }

  private func renew(_ c: Credentials) async throws -> Credentials {
    if let renewal { return try await renewal.value }
    let transport = transport
    let now = now
    let task = Task<Credentials, Error> {
      guard let refresh = c.refreshToken else { throw APIError.signedOut }
      let ep = try await self.endpointsFor(c.installation)
      do {
        let r = try await OAuth.refresh(refresh, endpoints: ep, installation: c.installation, transport: transport)
        var next = c
        next.accessToken = r.accessToken
        next.refreshToken = r.refreshToken ?? refresh
        next.expiresAt = r.expiresIn.map { now().addingTimeInterval(TimeInterval($0)) }
        return next
      }
      catch SignInError.expired { throw APIError.signedOut }
    }
    renewal = task
    defer { renewal = nil }
    do {
      let next = try await task.value
      try? store.save(next)
      credentials = next
      return next
    }
    catch APIError.signedOut {
      forget()
      throw APIError.signedOut
    }
  }

  private func endpointsFor(_ installation: Installation) async throws -> OAuth.Endpoints {
    if let endpoints { return endpoints }
    guard let ep = try await OAuth.discover(installation, transport: transport) else { throw APIError.signedOut }
    endpoints = ep
    return ep
  }
}
