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
  /// True when nothing is stored any more.
  @discardableResult func delete() -> Bool
}

/// A token to send, tied to the connection it belongs to. `generation` changes with every sign-in and sign-out, so an
/// answer that arrives after the person switched connections is never applied to the new one.
public struct Authorization: Sendable, Equatable {
  public let installation: Installation
  public let token: String
  public let generation: Int
}

/// Hands out a valid access token, renewing it when it is about to expire. One renewal at a time, ever: the server
/// rotates refresh tokens and revokes the whole connection if an old one is used twice, so two renewals racing (a
/// poll and a click, or a Mac waking up) would sign the person out.
public actor Session {
  private let store: SecretStore
  private let transport: Transport
  private var credentials: Credentials?
  private var generation = 0
  private var renewal: Task<Authorization, Error>?
  /// The installation's OAuth endpoints, kept for the connection that found them.
  private var endpoints: (generation: Int, value: OAuth.Endpoints)?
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
    startOver()
    credentials = new
  }

  /// The connection as it is now: a sign-in prepared from here (a consent, a token typed) is kept only if nothing
  /// changed meanwhile. Saving and forgetting both happen here, in order, so a sign-out always wins over an older one.
  public var currentGeneration: Int { generation }

  /// Signs in only if there was no sign-out and no other sign-in since `expected`. False (and nothing saved) otherwise.
  public func signIn(_ new: Credentials, ifStill expected: Int) throws -> Bool {
    guard expected == generation else { return false }
    try signIn(new)
    return true
  }

  /// Ends the connection on the server (OAuth) and forgets it here. False when the Keychain could not delete it.
  /// The connection is forgotten first, so a sign-in made while the revocation is under way is never touched.
  public func signOut() async -> Bool {
    let c = credentials
    let deleted = forget()
    if let c, c.kind == .oauth, let refresh = c.refreshToken, let ep = try? await OAuth.discover(c.installation, transport: transport) {
      await OAuth.revoke(refresh, endpoints: ep, installation: c.installation, transport: transport)
    }
    return deleted
  }

  /// Forgets the connection here, when the server no longer accepts it: the next launch asks to sign in again.
  @discardableResult public func forget() -> Bool {
    startOver()
    credentials = nil
    return store.delete()
  }

  /// Forgets the connection only if `refused` still belongs to it; false when the person has moved on.
  public func forget(ifStill refused: Authorization) -> Bool {
    // A newer token of the same connection (another request renewed it meanwhile) is not the one refused.
    guard refused.generation == generation, credentials?.accessToken == refused.token else { return false }
    forget()
    return true
  }

  /// A token to send now. Renews an OAuth token in its last minute.
  public func authorization() async throws -> Authorization {
    guard let c = credentials else { throw APIError.signedOut }
    if c.kind == .oauth, c.expiresAt.map({ $0.timeIntervalSince(now()) <= 60 }) ?? true {
      return try await renew(c)
    }
    return Authorization(installation: c.installation, token: c.accessToken, generation: generation)
  }

  /// After the server refused `refused` (a 401): a renewed token for the same connection, or `signedOut`.
  public func authorization(renewingAfter refused: Authorization) async throws -> Authorization {
    guard refused.generation == generation, let c = credentials else { throw APIError.superseded }
    guard c.kind == .oauth else {
      forget() // a personal token the server refused: revoked or expired
      throw APIError.signedOut
    }
    if c.accessToken != refused.token { return Authorization(installation: c.installation, token: c.accessToken, generation: generation) }
    return try await renew(c)
  }

  private func startOver() {
    generation += 1
    renewal?.cancel()
    renewal = nil
    endpoints = nil
  }

  /// Waits for the renewal under way, or starts one. Only the renewal itself applies its result, once, and only to
  /// the connection it started from.
  private func renew(_ c: Credentials) async throws -> Authorization {
    if let renewal { return try await renewal.value }
    let gen = generation
    let task = Task { try await self.performRenewal(c, generation: gen) }
    renewal = task
    return try await task.value
  }

  private func performRenewal(_ c: Credentials, generation gen: Int) async throws -> Authorization {
    // Within one connection only this renewal can be under way, so it is the one to clear; a sign-in or sign-out
    // has already cleared it otherwise.
    defer { if gen == generation { renewal = nil } }
    do {
      guard let refresh = c.refreshToken else { throw APIError.signedOut }
      let ep = try await endpointsFor(c.installation, generation: gen)
      let r = try await OAuth.refresh(refresh, endpoints: ep, installation: c.installation, transport: transport)
      guard gen == generation else { throw APIError.superseded } // signed out or in elsewhere meanwhile
      var next = c
      next.accessToken = r.accessToken
      next.refreshToken = r.refreshToken ?? refresh
      next.expiresAt = r.expiresIn.map { now().addingTimeInterval(TimeInterval($0)) }
      credentials = next
      // The server has already retired the old refresh token: if the Keychain cannot take the new one, forget the old
      // one too, or the next launch would send it again and the server would revoke the connection.
      do { try store.save(next) } catch { store.delete() }
      return Authorization(installation: next.installation, token: next.accessToken, generation: gen)
    }
    catch APIError.superseded { throw APIError.superseded }
    catch {
      guard gen == generation else { throw APIError.superseded }
      if case APIError.signedOut = error { forget(); throw error }
      if case SignInError.expired = error { forget(); throw APIError.signedOut }
      // Any other failure (no network) keeps the refresh token: whether the server used it or not, sending it again
      // is never worse. If it was used, the server revokes the connection and the app asks to sign in, which is what
      // setting it aside would have asked anyway.
      throw error
    }
  }

  private func endpointsFor(_ installation: Installation, generation gen: Int) async throws -> OAuth.Endpoints {
    if let endpoints, endpoints.generation == gen { return endpoints.value }
    guard let ep = try await OAuth.discover(installation, transport: transport) else { throw APIError.signedOut }
    // The answer may arrive after a sign-in elsewhere: never keep it for the new connection.
    guard gen == generation else { throw APIError.superseded }
    endpoints = (gen, ep)
    return ep
  }

}
