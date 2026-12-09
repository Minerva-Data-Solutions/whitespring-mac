// The app's window: the installation's own web app, in a WKWebView with its own cookies (kept between launches), so
// the person signs in once, there. Pages of the installation stay in the window; any other address opens in the
// default browser. The same window also gives the menu bar its access: the installation's OAuth consent page, shown
// here, answers through the app's private scheme, which never leaves the app.
import AppKit
import SwiftUI
import WebKit
import WhitespringKit

@MainActor
@Observable
final class WebController: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
  /// A new one after each sign-out, so nothing of the previous session (history, cached pages) stays in the window.
  private(set) var webView: WKWebView
  /// The last page could not be loaded (no network, or the installation is down).
  private(set) var failed = false
  private(set) var title = L.appName
  /// Called when the page changes, history changes included (the web app navigates without reloading).
  @ObservationIgnored var onPage: (() -> Void)?

  @ObservationIgnored private var installation: Installation?
  /// Changes each time the window opens an installation or signs out: work started for an earlier one is dropped.
  @ObservationIgnored private var epoch = 0
  /// The OAuth consent waiting for its answer: only a callback from that web view's own page with its `state` ends it.
  private struct Consent {
    let answer: CheckedContinuation<URL?, Never>
    let state: String
    let webView: WKWebView
  }
  @ObservationIgnored private var consent: Consent?
  @ObservationIgnored private var observations: [NSKeyValueObservation] = []
  @ObservationIgnored private var popups: [NSWindow] = []
  @ObservationIgnored private var downloads: [ObjectIdentifier: URL] = [:]

  override init() {
    webView = Self.makeWebView()
    super.init()
    attach(webView)
  }

  private static func makeWebView() -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .default()
    config.applicationNameForUserAgent = "WhitespringMac/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")"
    let view = WKWebView(frame: .zero, configuration: config)
    view.allowsBackForwardNavigationGestures = true
    view.allowsMagnification = true
    return view
  }

  private func attach(_ view: WKWebView) {
    view.navigationDelegate = self
    view.uiDelegate = self
    observations = [
      view.observe(\.title) { [weak self] web, _ in
        MainActor.assumeIsolated { self?.title = (web.title?.isEmpty == false ? web.title : nil) ?? L.appName }
      },
      view.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.onPage?() } },
    ]
  }

  // MARK: Loading

  func open(_ installation: Installation) {
    epoch += 1
    finishConsent(nil)
    self.installation = installation
    failed = false
    webView.load(URLRequest(url: installation.today))
  }

  func reload() {
    failed = false
    if webView.url == nil, let installation { webView.load(URLRequest(url: installation.today)) } else { webView.reload() }
  }

  func goHome() { if let installation { webView.load(URLRequest(url: installation.today)) } }

  /// Signs out of the web too (asked of the server for at most 5 s), closes the windows the page opened and forgets
  /// every cookie, stored page and the history of the app.
  func signOut() async {
    epoch += 1
    finishConsent(nil)
    let old = webView
    let origin = installation?.origin
    installation = nil
    failed = false
    old.uiDelegate = nil // the old page can no longer open windows (it returns null) while it signs out
    closePopups()
    webView = Self.makeWebView()
    attach(webView)
    if let origin, let url = old.url, Self.same(url, origin) {
      _ = try? await old.callAsyncJavaScript(
        "await fetch(url, { method: 'POST', credentials: 'same-origin', headers: { 'content-type': 'application/json' }, body: '{}', redirect: 'error', signal: AbortSignal.timeout(5000) })",
        arguments: ["url": origin.appending(path: "api/auth/sign-out").absoluteString], contentWorld: .defaultClient)
    }
    old.stopLoading()
    old.navigationDelegate = nil
    await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
  }

  private func closePopups() {
    for window in popups {
      if let view = window.contentView as? WKWebView {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
      }
      window.close()
    }
    popups.removeAll()
  }

  /// Who is signed in on the web, by the session's own `GET /me`. Asked from a world of its own, with the address built
  /// here (not resolved by the page) and no redirects followed.
  enum WebPerson: Equatable {
    case signedIn(email: String)
    case signedOut
    case unknown // no answer (offline, another page, a check that timed out)
  }

  func webPerson() async -> WebPerson {
    guard let installation, let url = webView.url, isInstallation(url), !url.path().hasPrefix("/oauth") else { return .unknown }
    let me = installation.api.appending(path: "me").absoluteString
    let answer = try? await webView.callAsyncJavaScript("""
      const r = await fetch(url, { credentials: 'same-origin', redirect: 'error', signal: AbortSignal.timeout(10000) });
      if (r.url !== url) return null;
      if (r.status === 401) return '';
      if (r.status !== 200) return null;
      const me = await r.json();
      return typeof me.email === 'string' ? me.email : null
      """, arguments: ["url": me], contentWorld: .defaultClient)
    switch answer as? String {
    case nil: return .unknown
    case "": return .signedOut
    case let email?: return .signedIn(email: email)
    }
  }

  func signedInOnWeb() async -> Bool {
    if case .signedIn = await webPerson() { return true }
    return false
  }

  // MARK: Access for the menu bar (OAuth, inside the window)

  /// Shows the installation's consent page in the window and waits for the answer. Nil when the person went elsewhere,
  /// the page could not load, or the window moved on (sign-out, another installation): a token obtained for a window
  /// that moved on is revoked, never kept. Afterwards the window goes back to the page it was on.
  func authorize(transport: Transport) async throws -> Credentials? {
    guard let installation, consent == nil else { return nil }
    let mine = epoch
    guard let endpoints = try await OAuth.discover(installation, transport: transport) else { throw SignInError.oauthOff }
    guard mine == epoch, consent == nil else { return nil }
    let pkce = OAuth.PKCE()
    let state = OAuth.randomToken()
    let view = webView
    // Back to where the person was, unless that was a sign-in page (the web app would only send them on from there).
    let signInPages = ["/oauth", "/login", "/forgot", "/reset", "/invite"]
    let back = view.url.flatMap { url in isInstallation(url) && !signInPages.contains { url.path().hasPrefix($0) } ? url : nil } ?? installation.today
    let callback: URL? = await withCheckedContinuation { answer in
      consent = Consent(answer: answer, state: state, webView: view)
      view.load(URLRequest(url: OAuth.authorizationURL(endpoints, installation: installation, pkce: pkce, state: state)))
    }
    guard mine == epoch else { return nil }
    if webView.url.map({ $0.path().hasPrefix("/oauth") }) ?? true { webView.load(URLRequest(url: back)) }
    guard let callback else { return nil }
    let code = try OAuth.code(from: callback, state: state, issuer: endpoints.issuer)
    let token = try await OAuth.exchange(code: code, pkce: pkce, endpoints: endpoints, installation: installation, transport: transport)
    guard mine == epoch else {
      if let refresh = token.refreshToken { await OAuth.revoke(refresh, endpoints: endpoints, installation: installation, transport: transport) }
      return nil
    }
    return Credentials(installation: installation, kind: .oauth, accessToken: token.accessToken, refreshToken: token.refreshToken,
                       expiresAt: token.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) })
  }

  private func finishConsent(_ url: URL?) {
    consent?.answer.resume(returning: url)
    consent = nil
  }

  // MARK: Where each address opens

  private static func same(_ url: URL, _ origin: URL) -> Bool {
    url.scheme?.lowercased() == origin.scheme && url.host()?.lowercased() == origin.host()?.lowercased() && url.port == origin.port
  }

  private func isInstallation(_ url: URL) -> Bool { installation.map { Self.same(url, $0.origin) } ?? false }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
    guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return (.cancel, preferences) }
    let mainFrame = action.targetFrame?.isMainFrame ?? true
    if scheme == OAuth.callbackScheme { // the consent's answer: only ever read here, never opened
      if let c = consent, webView === c.webView, action.sourceFrame.isMainFrame, mainFrame,
         action.sourceFrame.securityOrigin.host.lowercased() == installation?.origin.host()?.lowercased(),
         URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value == c.state {
        finishConsent(url)
      }
      return (.cancel, preferences)
    }
    if action.shouldPerformDownload { return (.download, preferences) }
    switch scheme {
    case "about", "blob": return (.allow, preferences)
    case "data": return (mainFrame ? .cancel : .allow, preferences)
    case "http", "https":
      if isInstallation(url) { return (.allow, preferences) }
      if mainFrame { NSWorkspace.shared.open(url) } // another site: the person's own browser, never this window
      return (.cancel, preferences)
    default: // mailto:, tel:, webcal:…
      if mainFrame { NSWorkspace.shared.open(url) }
      return (.cancel, preferences)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    if let http = response.response as? HTTPURLResponse,
       http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true { return .download }
    return response.canShowMIMEType ? .allow : .download
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    // Left the consent page without answering it: the menu bar stays as it was.
    if let c = consent, webView === c.webView, let url = webView.url, !url.path().hasPrefix("/oauth") { finishConsent(nil) }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === self.webView else { return }
    failed = false
    onPage?()
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let e = error as NSError
    // Cancelled loads, and ones turned into downloads or handed to the browser, are not failures.
    if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
    if e.domain == WKError.errorDomain && e.code == 102 { return } // frame load interrupted by a policy change
    if let c = consent, webView === c.webView { finishConsent(nil) } // the consent page itself did not load
    if webView === self.webView { failed = true }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    let e = error as NSError
    if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
    if let c = consent, webView === c.webView { finishConsent(nil) } // the consent page broke off while loading
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

  // MARK: Windows the page opens, files it asks for

  /// A page of the installation (or a blank one the page fills in, like the PDF preview) opens in a window of its own;
  /// anything else goes to the browser.
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    // Only the window of the installation open now (or one of its own windows) opens windows.
    guard installation != nil, webView === self.webView || popups.contains(where: { $0.contentView === webView }) else { return nil }
    if let url = action.request.url, let scheme = url.scheme?.lowercased(), scheme != "about", !isInstallation(url) {
      if ["http", "https", "mailto"].contains(scheme) { NSWorkspace.shared.open(url) }
      return nil
    }
    let child = WKWebView(frame: .zero, configuration: configuration)
    child.navigationDelegate = self
    child.uiDelegate = self
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1000), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    window.title = L.appName
    window.contentView = child
    window.isReleasedWhenClosed = false
    window.center()
    popups.append(window)
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
      MainActor.assumeIsolated { self?.popups.removeAll { $0 === window || !$0.isVisible } }
    }
    window.makeKeyAndOrderFront(nil)
    return child
  }

  func webViewDidClose(_ webView: WKWebView) { webView.window?.close() }

  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = parameters.allowsDirectories
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    let answer = if let window = webView.window { await panel.beginSheetModal(for: window) } else { panel.runModal() }
    return answer == .OK ? panel.urls : nil
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
    let alert = NSAlert()
    alert.messageText = message
    if let window = webView.window { _ = await alert.beginSheetModal(for: window) } else { alert.runModal() }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: L.ok)
    alert.addButton(withTitle: L.cancel)
    let answer = if let window = webView.window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
    return answer == .alertFirstButtonReturn
  }

  // MARK: Downloads: to the Downloads folder, like a browser

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

  func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
    let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    let destination = Downloads.freeName(in: folder, for: suggestedFilename)
    downloads[ObjectIdentifier(download)] = destination
    return destination
  }

  func downloadDidFinish(_ download: WKDownload) {
    guard let file = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
    // What browsers send: the Downloads stack in the Dock bounces.
    DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: file.path)
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    downloads.removeValue(forKey: ObjectIdentifier(download))
  }
}

// MARK: - The window

@MainActor
final class MainWindow {
  private unowned let model: AppModel
  private var window: NSWindow?

  init(model: AppModel) { self.model = model }

  func show() {
    if window == nil {
      let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                       backing: .buffered, defer: false)
      let host = NSHostingView(rootView: MainView(model: model))
      host.sizingOptions = [] // the window decides its size, not the page
      w.contentView = host
      w.title = L.appName
      w.minSize = NSSize(width: 720, height: 480)
      w.isReleasedWhenClosed = false
      w.tabbingMode = .disallowed
      if !w.setFrameUsingName("main") { w.center() }
      w.setFrameAutosaveName("main")
      window = w
    }
    NSApp.activate()
    window!.makeKeyAndOrderFront(nil)
  }

  func setTitle(_ title: String) { window?.title = title }
}

struct MainView: View {
  let model: AppModel

  var body: some View {
    Group {
      if model.installation != nil {
        WebView(webView: model.web.webView)
          .id(ObjectIdentifier(model.web.webView)) // a fresh view after a sign-out
          .overlay { if model.web.failed { Unreachable(model: model) } }
      }
      else {
        ConnectView(model: model)
      }
    }
    .onChange(of: model.web.title, initial: true) { _, title in model.window.setTitle(model.installation == nil ? L.appName : title) }
  }
}

private struct WebView: NSViewRepresentable {
  let webView: WKWebView
  func makeNSView(context: Context) -> WKWebView { webView }
  func updateNSView(_ view: WKWebView, context: Context) {}
}

private struct Unreachable: View {
  let model: AppModel

  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: "wifi.slash").font(.largeTitle).foregroundStyle(.secondary)
      Text(L.webUnreachable(model.installation?.host ?? "")).font(.headline)
      Text(L.offlineHelp).foregroundStyle(.secondary)
      Button(L.retry) { model.web.reload() }.keyboardShortcut(.defaultAction)
    }
    .padding(40)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.background)
  }
}

/// The first launch: which installation. Then the window shows its sign-in page.
private struct ConnectView: View {
  let model: AppModel
  @State private var address = ""
  @State private var working = false
  @State private var note: String?

  var body: some View {
    VStack(spacing: 16) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
      Text(L.connectTitle).font(.title2.bold())
      Text(L.addressHelp).foregroundStyle(.secondary).multilineTextAlignment(.center)
      TextField(L.address, text: $address, prompt: Text("whitespring.example.com"))
        .textFieldStyle(.roundedBorder)
        .textContentType(.URL)
        .frame(width: 320)
        .onSubmit(go)
      Button(working ? L.connecting : L.continueLabel, action: go)
        .keyboardShortcut(.defaultAction)
        .disabled(working || model.signingOut || address.trimmingCharacters(in: .whitespaces).isEmpty)
      if let note { Text(note).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently) }
    }
    .padding(48)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func go() {
    guard let installation = Installation(typed: address) else { note = L.badAddress; return }
    working = true
    note = nil
    Task {
      defer { working = false }
      if let problem = await model.choose(installation) { note = problem }
    }
  }
}
