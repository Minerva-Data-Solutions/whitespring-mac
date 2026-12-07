// The one door to the network, so tests can stand in for the server.
import Foundation

public protocol Transport: Sendable {
  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real network. Ephemeral: no cookies, no cache on disk; a request gives up after 20 s.
public struct URLSessionTransport: Transport {
  private let session: URLSession

  public init() {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 20
    config.httpCookieStorage = nil
    config.urlCache = nil
    session = URLSession(configuration: config)
  }

  public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }
}
