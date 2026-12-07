// The calls the app makes to `/api/v1`, as the person signed in. Actions carry an Idempotency-Key, so a double click or
// a retry never does anything twice.
import Foundation

public enum APIError: Error, Equatable, Sendable {
  /// No connection, or it was revoked: the person has to sign in.
  case signedOut
  /// The network is down or the installation does not answer.
  case offline
  /// The server said no, with its stable code (`data.code`), e.g. `timer_running`, `forbidden`.
  case server(code: String, status: Int)
  /// The answer belongs to a connection the person has since left: ignore it.
  case superseded
}

public struct APIClient: Sendable {
  private let session: Session
  private let transport: Transport

  public init(session: Session, transport: Transport) {
    self.session = session
    self.transport = transport
  }

  public func me() async throws -> Me { try await call("GET", "me") }
  public func timer() async throws -> TimerState { try await call("GET", "timer") }
  public func nextTask() async throws -> NextTask { try await call("GET", "assist/next-task") }
  public func start(taskId: String) async throws { let _: Done = try await call("POST", "timer/start", body: ["taskId": taskId]) }
  public func switchTo(taskId: String) async throws { let _: Done = try await call("POST", "timer/switch", body: ["taskId": taskId]) }
  public func stop() async throws { let _: Done = try await call("POST", "timer/stop", body: [:]) }
  /// A new item on the person's quick list, for `day` (YYYY-MM-DD). Sending it again with the same `key` (after an
  /// answer that never arrived) adds it once.
  public func addQuickItem(title: String, day: String, key: String) async throws {
    let _: Done = try await call("POST", "quick-items", body: ["title": title, "day": day], key: key)
  }

  private func call<T: Decodable>(_ method: String, _ path: String, body: [String: String]? = nil, key: String? = nil) async throws -> T {
    let auth = try await session.authorization()
    var request = URLRequest(url: auth.installation.api.appending(path: path))
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(key ?? UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
      request.httpBody = try JSON.encoder.encode(body)
    }
    var (data, http) = try await send(request, token: auth.token)
    if http.statusCode == 401 {
      // Maybe the token expired early: renew it, for this same connection only, and repeat once.
      let again = try await session.authorization(renewingAfter: auth)
      (data, http) = try await send(request, token: again.token)
      if http.statusCode == 401 { throw await session.forget(ifStill: again) ? APIError.signedOut : APIError.superseded }
    }
    guard (200..<300).contains(http.statusCode) else { throw APIError.server(code: Self.code(data) ?? "http_\(http.statusCode)", status: http.statusCode) }
    return try JSON.decoder.decode(T.self, from: data)
  }

  private func send(_ request: URLRequest, token: String) async throws -> (Data, HTTPURLResponse) {
    var r = request
    r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    do { return try await transport.send(r) }
    catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut, .dnsLookupFailed].contains(e.code) {
      throw APIError.offline
    }
  }

  /// `{ "data": { "code": "…" } }`, as Whitespring's API reports errors.
  static func code(_ data: Data) -> String? {
    struct Body: Decodable { struct Inner: Decodable { let code: String? }; let data: Inner? }
    return (try? JSONDecoder().decode(Body.self, from: data))?.data?.code
  }
}
