// Signing in: the system's own sign-in sheet (ASWebAuthenticationSession) on the installation's OAuth page, which comes
// back through the app's private scheme. It shares the browser's cookies, so a person already signed in on the web
// only has to approve.
import AppKit
import AuthenticationServices
import WhitespringKit

@MainActor
final class SignInFlow: NSObject, ASWebAuthenticationPresentationContextProviding {
  private var running: ASWebAuthenticationSession?

  nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? NSWindow() }
  }

  /// Nil when the person closed the sheet.
  func run(_ installation: Installation, transport: Transport) async throws -> Credentials? {
    guard let endpoints = try await OAuth.discover(installation, transport: transport) else { throw SignInError.oauthOff }
    let pkce = OAuth.PKCE()
    let state = OAuth.randomToken()
    let url = OAuth.authorizationURL(endpoints, installation: installation, pkce: pkce, state: state)
    let callback: URL? = try await withCheckedThrowingContinuation { cont in
      let session = Self.session(url, resuming: cont)
      session.presentationContextProvider = self
      session.prefersEphemeralWebBrowserSession = false
      running = session
      session.start()
    }
    running = nil
    guard let callback else { return nil }
    let code = try OAuth.code(from: callback, state: state, issuer: endpoints.issuer)
    let token = try await OAuth.exchange(code: code, pkce: pkce, endpoints: endpoints, installation: installation, transport: transport)
    return Credentials(installation: installation, kind: .oauth, accessToken: token.accessToken, refreshToken: token.refreshToken,
                       expiresAt: token.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) })
  }

  /// The system answers on one of its own queues, not the main thread: the handler is built outside the main actor so
  /// Swift does not stop the app for running it there (0.1.0 crashed on every sign-in).
  private nonisolated static func session(_ url: URL, resuming cont: CheckedContinuation<URL?, Error>) -> ASWebAuthenticationSession {
    ASWebAuthenticationSession(url: url, callback: .customScheme(OAuth.callbackScheme)) { url, error in
      if let url { cont.resume(returning: url) }
      else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin { cont.resume(returning: nil) }
      else { cont.resume(throwing: error ?? SignInError.server("no_callback")) }
    }
  }
}
