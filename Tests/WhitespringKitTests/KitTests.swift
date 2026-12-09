import Foundation
import Testing
@testable import WhitespringKit

/// A stand-in server: answers by method and path, and remembers what it was sent.
final class FakeServer: Transport, @unchecked Sendable {
  private let lock = NSLock()
  private var _requests: [URLRequest] = []
  private let handler: @Sendable (URLRequest) -> (Int, String)

  init(_ handler: @escaping @Sendable (URLRequest) -> (Int, String)) { self.handler = handler }

  var requests: [URLRequest] { lock.withLock { _requests } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    lock.withLock { _requests.append(request) }
    try await Task.sleep(for: .milliseconds(20)) // long enough for two callers to overlap
    let (status, body) = handler(request)
    return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
  }
}

final class MemoryStore: SecretStore, @unchecked Sendable {
  private let lock = NSLock()
  private var value: Credentials?
  init(_ value: Credentials? = nil) { self.value = value }
  func load() -> Credentials? { lock.withLock { value } }
  func save(_ credentials: Credentials) throws { lock.withLock { value = credentials } }
  func delete() -> Bool { lock.withLock { value = nil }; return true }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var n = 0
  func next() -> Int { lock.withLock { n += 1; return n } }
}

let ins = Installation(typed: "ops.example.com")!
let discovery = #"{"issuer":"https://ops.example.com","authorization_endpoint":"https://ops.example.com/oauth/authorize","token_endpoint":"https://ops.example.com/oauth/token","revocation_endpoint":"https://ops.example.com/oauth/revoke"}"#
let timerJSON = #"{"current":{"id":"e1","userId":"u","taskId":"t1","taskTitle":"Maquetar la fitxa","projectId":"p","projectName":"Web nova","startedAt":"2026-12-07T09:00:00.000Z","endedAt":null,"durationSeconds":null,"source":"timer","billable":true,"note":null,"needsReview":false,"locked":false},"last":null,"longRunning":false,"serverNow":"2026-12-07T10:15:30Z","hourBank":null}"#

@Suite struct InstallationTests {
  @Test func readsWhatAPersonTypes() {
    #expect(Installation(typed: " ops.example.com ")?.origin.absoluteString == "https://ops.example.com")
    #expect(Installation(typed: "https://ops.example.com/today?x=1")?.origin.absoluteString == "https://ops.example.com")
    #expect(Installation(typed: "http://localhost:3000")?.origin.absoluteString == "http://localhost:3000")
    #expect(Installation(typed: "http://ops.example.com") == nil) // plain http only on this Mac
    #expect(Installation(typed: "") == nil)
    #expect(ins.clientId == "https://ops.example.com/oauth/clients/mac")
    #expect(ins.resource == "https://ops.example.com/api/v1")
  }
}

@Suite struct SignInTests {
  @Test func pkceMatchesRFC7636() {
    #expect(OAuth.PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    #expect(OAuth.randomToken().count == 43)
  }

  @Test func discoveryAndTheSignInPage() async throws {
    let server = FakeServer { r in r.url!.path.contains("oauth-authorization-server") ? (200, discovery) : (404, "") }
    let ep = try #require(try await OAuth.discover(ins, transport: server))
    let url = OAuth.authorizationURL(ep, installation: ins, pkce: OAuth.PKCE(verifier: "v".padding(toLength: 43, withPad: "v", startingAt: 0)), state: "s1")
    let q = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
    #expect(q["client_id"] == "https://ops.example.com/oauth/clients/mac")
    #expect(q["redirect_uri"] == "app.whitespring.desktop:/oauth")
    #expect(q["resource"] == "https://ops.example.com/api/v1")
    #expect(q["code_challenge_method"] == "S256")
    #expect(q["state"] == "s1")
  }

  @Test func oauthOffAndAnIssuerElsewhere() async throws {
    #expect(try await OAuth.discover(ins, transport: FakeServer { _ in (404, "") }) == nil)
    let elsewhere = FakeServer { _ in (200, discovery.replacingOccurrences(of: "\"issuer\":\"https://ops.example.com\"", with: "\"issuer\":\"https://evil.example\"")) }
    await #expect(throws: SignInError.server("issuer_mismatch")) { try await OAuth.discover(ins, transport: elsewhere) }
  }

  @Test func theRedirectMustAnswerOurRequest() throws {
    let ok = URL(string: "app.whitespring.desktop:/oauth?code=abc&state=s1&iss=https://ops.example.com")!
    #expect(try OAuth.code(from: ok, state: "s1", issuer: "https://ops.example.com") == "abc")
    #expect(throws: SignInError.server("state_mismatch")) { try OAuth.code(from: ok, state: "other", issuer: "https://ops.example.com") }
    #expect(throws: SignInError.server("issuer_mismatch")) { try OAuth.code(from: ok, state: "s1", issuer: "https://elsewhere.example") }
    let denied = URL(string: "app.whitespring.desktop:/oauth?error=access_denied&state=s1&iss=https://ops.example.com")!
    #expect(throws: SignInError.denied) { try OAuth.code(from: denied, state: "s1", issuer: "https://ops.example.com") }
    for bad in ["app.whitespring.desktop://other/oauth?code=abc&state=s1&iss=https://ops.example.com",
                "app.whitespring.desktop:/elsewhere?code=abc&state=s1&iss=https://ops.example.com",
                "app.whitespring.desktop:/oauth?code=abc&state=s1&state=s2&iss=https://ops.example.com"] {
      #expect(throws: SignInError.server("bad_redirect")) { try OAuth.code(from: URL(string: bad)!, state: "s1", issuer: "https://ops.example.com") }
    }
    let noIssuer = URL(string: "app.whitespring.desktop:/oauth?code=abc&state=s1")!
    #expect(throws: SignInError.server("issuer_mismatch")) { try OAuth.code(from: noIssuer, state: "s1", issuer: "https://ops.example.com") }
  }
}

@Suite struct SessionTests {
  @Test func oneRenewalAtATime() async throws {
    let server = FakeServer { r in
      if r.url!.path.contains("oauth-authorization-server") { return (200, discovery) }
      if r.url!.path.hasSuffix("/oauth/token") { return (200, #"{"access_token":"new","refresh_token":"r2","expires_in":3600}"#) }
      return (404, "")
    }
    let store = MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-5)))
    let session = Session(store: store, transport: server)
    async let a = session.authorization()
    async let b = session.authorization()
    let (x, y) = try await (a, b)
    #expect(x.token == "new" && y.token == "new")
    #expect(server.requests.filter { $0.url!.path.hasSuffix("/oauth/token") }.count == 1)
    #expect(store.load()?.refreshToken == "r2")
  }

  @Test func aSignInPreparedBeforeASignOutIsNeverSaved() async throws {
    let store = MemoryStore(nil)
    let session = Session(store: store, transport: FakeServer { _ in (404, "") })
    let prepared = await session.currentGeneration // e.g. the consent starts here
    _ = await session.signOut()                      // the person signs out meanwhile
    let late = Credentials(installation: ins, kind: .oauth, accessToken: "late", refreshToken: "r")
    #expect(try await session.signIn(late, ifStill: prepared) == false)
    #expect(store.load() == nil)
    #expect(await session.isSignedIn == false)
    // Prepared after the sign-out, it is kept.
    let now = await session.currentGeneration
    #expect(try await session.signIn(late, ifStill: now))
    #expect(store.load() == late)
  }

  @Test func aRevokedConnectionSignsOut() async {
    let server = FakeServer { r in r.url!.path.contains("oauth-authorization-server") ? (200, discovery) : (400, #"{"error":"invalid_grant"}"#) }
    let store = MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "old", refreshToken: "r1", expiresAt: .distantPast))
    let session = Session(store: store, transport: server)
    await #expect(throws: APIError.signedOut) { try await session.authorization() }
    #expect(store.load() == nil)
  }

  @Test func aRenewalNeverLandsOnANewerConnection() async throws {
    let server = FakeServer { r in
      if r.url!.path.contains("oauth-authorization-server") { return (200, discovery) }
      if r.url!.path.hasSuffix("/oauth/token") { return (200, #"{"access_token":"new","refresh_token":"r2","expires_in":3600}"#) }
      return (404, "")
    }
    let store = MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "old", refreshToken: "r1", expiresAt: .distantPast))
    let session = Session(store: store, transport: server)
    let renewing = Task { try await session.authorization() }
    try await Task.sleep(for: .milliseconds(5)) // the renewal is on its way to the server
    let other = Credentials(installation: Installation(typed: "b.example.com")!, kind: .personalToken, accessToken: "ws_b")
    try await session.signIn(other)
    await #expect(throws: APIError.superseded) { try await renewing.value }
    #expect(store.load() == other)
    #expect(try await session.authorization().token == "ws_b")
  }

  @Test func aLateRefusalNeverSignsOutANewerConnection() async throws {
    let store = MemoryStore(Credentials(installation: ins, kind: .personalToken, accessToken: "ws_a"))
    let session = Session(store: store, transport: FakeServer { _ in (404, "") })
    let old = try await session.authorization()
    let other = Credentials(installation: Installation(typed: "b.example.com")!, kind: .personalToken, accessToken: "ws_b")
    try await session.signIn(other)
    await #expect(throws: APIError.superseded) { try await session.authorization(renewingAfter: old) }
    #expect(await session.forget(ifStill: old) == false)
    #expect(store.load() == other)
  }

  @Test func aLateRefusalOfAnOlderTokenKeepsTheNewerOne() async throws {
    let server = FakeServer { r in
      if r.url!.path.contains("oauth-authorization-server") { return (200, discovery) }
      if r.url!.path.hasSuffix("/oauth/token") { return (200, #"{"access_token":"t2","refresh_token":"r2","expires_in":3600}"#) }
      return (404, "")
    }
    let store = MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "t1", refreshToken: "r1", expiresAt: .distantFuture))
    let session = Session(store: store, transport: server)
    let t1 = try await session.authorization()
    let t2 = try await session.authorization(renewingAfter: t1) // another request renewed it
    #expect(t2.token == "t2")
    #expect(await session.forget(ifStill: t1) == false) // t1's late 401
    #expect(store.load()?.accessToken == "t2")
  }

  @Test func discoveryForAnEarlierConnectionIsNeverKept() async throws {
    let server = FakeServer { r in
      if r.url!.path.contains("oauth-authorization-server") {
        return (200, r.url!.host == "b.example.com" ? discovery.replacingOccurrences(of: "ops.example.com", with: "b.example.com") : discovery)
      }
      if r.url!.path.hasSuffix("/oauth/token") { return (200, #"{"access_token":"new","refresh_token":"r2","expires_in":3600}"#) }
      return (404, "")
    }
    let session = Session(store: MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "a", refreshToken: "r1", expiresAt: .distantPast)), transport: server)
    let renewing = Task { try await session.authorization() }
    try await Task.sleep(for: .milliseconds(5)) // discovery for ops.example.com is on its way
    let b = Installation(typed: "b.example.com")!
    try await session.signIn(Credentials(installation: b, kind: .oauth, accessToken: "b", refreshToken: "rb", expiresAt: .distantPast))
    _ = try? await renewing.value
    _ = try await session.authorization()
    let tokenCalls = server.requests.filter { $0.url!.path.hasSuffix("/oauth/token") }
    #expect(tokenCalls.allSatisfy { $0.url!.host == "b.example.com" || String(data: $0.httpBody ?? Data(), encoding: .utf8)?.contains("rb") == false })
    #expect(tokenCalls.last?.url!.host == "b.example.com")
  }

  @Test func signingOutForgetsBeforeTellingTheServer() async throws {
    let server = FakeServer { r in r.url!.path.contains("oauth-authorization-server") ? (200, discovery) : (200, "{}") }
    let store = MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "a", refreshToken: "r1", expiresAt: .distantFuture))
    let session = Session(store: store, transport: server)
    let leaving = Task { await session.signOut() }
    try await Task.sleep(for: .milliseconds(5)) // the revocation is on its way
    let other = Credentials(installation: Installation(typed: "b.example.com")!, kind: .personalToken, accessToken: "ws_b")
    try await session.signIn(other)
    #expect(await leaving.value)
    #expect(store.load() == other)
    #expect(server.requests.contains { $0.url!.path.hasSuffix("/oauth/revoke") })
  }

  @Test func aFailedRenewalLetsTheNextOneRunAlone() async throws {
    let calls = Counter()
    let server = FakeServer { r in
      if r.url!.path.contains("oauth-authorization-server") { return (200, discovery) }
      if r.url!.path.hasSuffix("/oauth/token") { return calls.next() == 1 ? (503, "{}") : (200, #"{"access_token":"new","refresh_token":"r2","expires_in":3600}"#) }
      return (404, "")
    }
    let session = Session(store: MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "old", refreshToken: "r1", expiresAt: .distantPast)), transport: server)
    async let a = try? session.authorization()
    async let b = try? session.authorization()
    _ = await (a, b) // both waited for the same failed renewal
    async let c = session.authorization()
    async let d = session.authorization()
    let (x, y) = try await (c, d)
    #expect(x.token == "new" && y.token == "new")
    #expect(server.requests.filter { $0.url!.path.hasSuffix("/oauth/token") }.count == 2)
  }
}

@Suite struct APITests {
  @Test func readsTheTimerAsThePerson() async throws {
    let server = FakeServer { _ in (200, timerJSON) }
    let session = Session(store: MemoryStore(Credentials(installation: ins, kind: .personalToken, accessToken: "ws_x")), transport: server)
    let t = try await APIClient(session: session, transport: server).timer()
    #expect(t.current?.taskTitle == "Maquetar la fitxa")
    #expect(server.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer ws_x")
    #expect(server.requests[0].url!.absoluteString == "https://ops.example.com/api/v1/timer")
  }

  @Test func actionsCarryAnIdempotencyKeyAndErrorsTheirCode() async throws {
    let server = FakeServer { r in r.url!.path.hasSuffix("/timer/start") ? (409, #"{"statusCode":409,"data":{"code":"timer_running"}}"#) : (200, "{}") }
    let session = Session(store: MemoryStore(Credentials(installation: ins, kind: .personalToken, accessToken: "ws_x")), transport: server)
    await #expect(throws: APIError.server(code: "timer_running", status: 409)) { try await APIClient(session: session, transport: server).start(taskId: "t1") }
    #expect(server.requests[0].value(forHTTPHeaderField: "Idempotency-Key")?.count == 36)
    #expect(String(data: server.requests[0].httpBody!, encoding: .utf8) == #"{"taskId":"t1"}"#)
  }

  @Test func aRefusedPersonalTokenSignsOutAndIsForgotten() async {
    let server = FakeServer { _ in (401, "{}") }
    let store = MemoryStore(Credentials(installation: ins, kind: .personalToken, accessToken: "ws_x"))
    let session = Session(store: store, transport: server)
    await #expect(throws: APIError.signedOut) { try await APIClient(session: session, transport: server).timer() }
    #expect(store.load() == nil) // the next launch asks to sign in, instead of trying a revoked token again
  }

  @Test func aRenewedTokenTheServerStillRefusesIsForgotten() async {
    let server = FakeServer { r in
      if r.url!.path.contains("oauth-authorization-server") { return (200, discovery) }
      if r.url!.path.hasSuffix("/oauth/token") { return (200, #"{"access_token":"new","refresh_token":"r2","expires_in":3600,"token_type":"Bearer"}"#) }
      return (401, "{}")
    }
    let store = MemoryStore(Credentials(installation: ins, kind: .oauth, accessToken: "old", refreshToken: "r1", expiresAt: .distantFuture))
    let session = Session(store: store, transport: server)
    await #expect(throws: APIError.signedOut) { try await APIClient(session: session, transport: server).timer() }
    #expect(store.load() == nil)
  }
}

@Suite struct FormatTests {
  @Test func elapsedOnTheServersClock() {
    let start = JSON.parseInstant("2026-12-07T09:00:00Z")!
    let serverNow = JSON.parseInstant("2026-12-07T10:15:30Z")!
    let readAt = Date(timeIntervalSince1970: 1_000)
    #expect(Format.elapsed(since: start, serverNow: serverNow, readAt: readAt, now: readAt) == "1:15")
    #expect(Format.elapsed(since: start, serverNow: serverNow, readAt: readAt, now: readAt.addingTimeInterval(45 * 60)) == "2:00")
    #expect(Format.elapsed(since: serverNow, serverNow: start, readAt: readAt, now: readAt) == "0:00") // never negative
  }

  @Test func shortTitlesAndTheDay() {
    #expect(Format.short("Maquetar la fitxa de producte de la botiga") == "Maquetar la fitxa de …".replacingOccurrences(of: " …", with: "…"))
    #expect(Format.short("Correu") == "Correu")
    #expect(Format.civilDay(JSON.parseInstant("2026-12-07T23:30:00Z")!, timeZone: TimeZone(identifier: "Europe/Andorra")!) == "2026-12-08")
  }
}

@Suite struct DownloadsTests {
  let folder = URL(filePath: "/Users/someone/Downloads")

  @Test func keepsTheSuggestedName() {
    #expect(Downloads.freeName(in: folder, for: "factura F-2026-0001.pdf", exists: { _ in false }).lastPathComponent == "factura F-2026-0001.pdf")
  }

  @Test func numbersANameAlreadyTaken() {
    let taken: Set<String> = ["hores.csv", "hores 2.csv"]
    #expect(Downloads.freeName(in: folder, for: "hores.csv", exists: { taken.contains($0.lastPathComponent) }).lastPathComponent == "hores 3.csv")
    #expect(Downloads.freeName(in: folder, for: "notes", exists: { $0.lastPathComponent == "notes" }).lastPathComponent == "notes 2")
  }

  @Test func neverLeavesTheFolder() {
    for bad in ["../../.ssh/authorized_keys", "/etc/passwd", "", "  ", ".zshrc", "a/../../b.txt"] {
      let url = Downloads.freeName(in: folder, for: bad, exists: { _ in false })
      #expect(url.deletingLastPathComponent().standardizedFileURL.path() == folder.standardizedFileURL.path() + "/", "\(bad)")
      #expect(!url.lastPathComponent.hasPrefix("."), "\(bad)")
    }
  }
}
