// What the app shows and does. The window is the installation's web app; the menu bar reads the timer every 30 s, when
// the Mac wakes and right after each action, and never changes anything on its own while offline. The server holds
// the truth.
import AppKit
import Observation
import ServiceManagement
import WhitespringKit

@MainActor
@Observable
final class AppModel {
  // Connection: the installation the window shows, and whether the menu bar has its own access to it (an OAuth token
  // approved once in the window, or a personal token where OAuth is off).
  private(set) var installation: Installation?
  private(set) var connected = false
  private(set) var connecting = false
  /// OAuth is off at this installation: Configuració asks for a personal token instead.
  private(set) var oauthOff = false
  /// Signing out is still cleaning up: no installation can be chosen until it ends.
  private(set) var signingOut = false
  /// Changes when the person chooses an installation or signs out: a connection that ends later is not kept.
  private var epoch = 0
  private(set) var me: Me?
  // What the server said, and when the app read it (to keep counting on the server's clock).
  private(set) var timer: TimerState?
  private(set) var readAt = Date()
  private(set) var next: NextTask?
  private var nextReadAt: Date?
  // State of the app itself
  private(set) var offline = false
  private(set) var busy = false
  private(set) var message: String?
  var shortcut: ShortcutChoice {
    didSet {
      guard shortcut != oldValue else { return }
      if registerShortcut() { UserDefaults.standard.set(shortcut.id, forKey: "shortcut") }
      else { message = L.shortcutTaken(shortcut.label); shortcut = oldValue } // keep the one that works
    }
  }

  let transport: Transport = URLSessionTransport()
  private let session: Session
  private let api: APIClient
  private var poller: Timer?
  /// Set when the message came from a background read, so the next good read can clear it.
  private var messageFromRead = false
  /// Counts reads and actions: a read applies its answer only if nothing newer started meanwhile, so a slow read never
  /// brings back a timer an action has just stopped.
  private var revision = 0
  @ObservationIgnored private(set) lazy var capture = QuickCaptureController(model: self)
  @ObservationIgnored private(set) lazy var settings = SettingsWindow(model: self)
  @ObservationIgnored private(set) lazy var window = MainWindow(model: self)
  let web = WebController()
  /// Right after choosing an installation: the menu bar asks for its access as soon as the person is signed in on the
  /// web, once. Later it is asked for from the menu or Configuració, never by itself.
  private var connectAfterSignIn = false
  private var checkingWeb = false
  private var recheckWeb = false

  init() {
    session = Session(store: KeychainStore(), transport: transport)
    api = APIClient(session: session, transport: transport)
    shortcut = ShortcutChoice.with(id: UserDefaults.standard.string(forKey: "shortcut"))
    Task { await start() }
  }

  // MARK: What the menu bar shows

  var running: TimeEntry? { timer?.current }

  /// `Maquetar la fitxa · 1:15` while the timer runs; nothing otherwise (the icon is enough).
  var barTitle: String? {
    guard let t = timer, let c = t.current else { return nil }
    let elapsed = Format.elapsed(since: c.startedAt, serverNow: t.serverNow, readAt: readAt, now: Date())
    return "\(Format.short(c.taskTitle ?? L.running, limit: 18)) · \(elapsed)"
  }

  var runningElapsed: String? {
    guard let t = timer, let c = t.current else { return nil }
    return Format.elapsed(since: c.startedAt, serverNow: t.serverNow, readAt: readAt, now: Date())
  }

  /// Tasks to switch to or start: the suggestion first, then the alternatives, at most 8 (spec, INICIAL).
  var candidates: [SuggestedTask] {
    guard let n = next else { return [] }
    return Array(([n.task].compactMap { $0 } + n.alternatives).filter { $0.id != running?.taskId }.prefix(8))
  }

  // MARK: Lifecycle

  private func start() async {
    let saved = await session.installation
    installation = saved ?? Self.storedInstallation
    connected = saved != nil
    web.onPage = { [weak self] in self?.pageChanged() }
    if let installation { web.open(installation) }
    window.show()
    if !registerShortcut() { message = L.shortcutTaken(shortcut.label) }
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshSoon() }
    }
    poller = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshSoon() }
    }
    poller?.tolerance = 5 // let macOS group the wake-ups (battery)
    await refresh()
  }

  @discardableResult
  private func registerShortcut() -> Bool {
    Hotkey.shared.register(shortcut) { [weak self] in self?.capture.show() }
  }

  func refreshSoon() { Task { await refresh() } }

  func refresh() async {
    guard connected else { return }
    revision += 1
    let mine = revision
    do {
      let t = try await api.timer()
      guard mine == revision else { return }
      timer = t
      readAt = Date()
      offline = false
      if messageFromRead { message = nil; messageFromRead = false }
      if me == nil { let m = try await api.me(); if mine == revision { me = m } }
      if nextReadAt.map({ Date().timeIntervalSince($0) > 120 }) ?? true {
        let n = try await api.nextTask()
        guard mine == revision else { return }
        next = n
        nextReadAt = Date()
      }
    }
    catch { if mine == revision { handle(error, fromRead: true) } }
  }

  // MARK: Actions

  func stop() { act { try await self.api.stop() } }
  func start(_ task: SuggestedTask) {
    act { if self.running == nil { try await self.api.start(taskId: task.id) } else { try await self.api.switchTo(taskId: task.id) } }
  }

  /// Adds to today's quick list; true when it was added.
  func addQuickItem(_ title: String, day: String, key: String) async -> Bool {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return false }
    do { try await api.addQuickItem(title: t, day: day, key: key); return true }
    catch { handle(error); return false }
  }

  func openWindow() { window.show() }

  private func act(_ work: @escaping () async throws -> Void) {
    guard !busy else { return }
    busy = true
    message = nil
    messageFromRead = false
    revision += 1 // reads already on their way are older than this action
    Task {
      defer { busy = false }
      do {
        try await work()
        nextReadAt = nil
        await refresh()
      }
      catch { handle(error) }
    }
  }

  private func handle(_ error: Error, fromRead: Bool = false) {
    messageFromRead = fromRead
    switch error {
    case APIError.superseded: return
    case APIError.offline: offline = true
    case APIError.signedOut:
      connected = false
      me = nil
      timer = nil
      next = nil
      message = L.expired
    case APIError.server(let code, _): offline = false; message = L.errorText(code)
    default: message = L.unreachable
    }
  }

  // MARK: Choosing the installation, connecting the menu bar, signing out

  private static let installationKey = "installation"
  private static var storedInstallation: Installation? {
    UserDefaults.standard.string(forKey: installationKey).flatMap(Installation.init(typed:))
  }

  /// Opens an installation in the window; the answer is what to tell the person when it is not one.
  func choose(_ installation: Installation) async -> String? {
    var check = URLRequest(url: installation.api.appending(path: "settings/public"))
    check.timeoutInterval = 15
    guard let (_, http) = try? await transport.send(check) else { return L.unreachable }
    guard http.statusCode == 200 else { return L.notWhitespring }
    guard !signingOut, self.installation == nil else { return nil }
    UserDefaults.standard.set(installation.origin.absoluteString, forKey: Self.installationKey)
    epoch += 1
    self.installation = installation
    oauthOff = false
    connectAfterSignIn = true
    web.open(installation)
    return nil
  }

  /// The web app moved to another page: right after choosing the installation, connect the menu bar once the person
  /// has signed in there.
  /// The web app moved to another page. The window decides who is signed in: right after choosing the installation the
  /// menu bar connects once the person has signed in there, and while it is connected it follows the window: signing
  /// out on the web (or someone else signing in) ends the menu bar's access too.
  private func pageChanged() {
    guard installation != nil, !connecting else { return }
    guard connected || connectAfterSignIn else { return }
    // One check at a time; a page change during a check asks for another one when it ends, so the latest page always
    // gets its check (the person may finish signing in while an earlier check is still on its way).
    if checkingWeb { recheckWeb = true; return }
    checkingWeb = true
    recheckWeb = false
    let mine = epoch
    Task {
      let person = await web.webPerson()
      checkingWeb = false
      guard mine == epoch else { return }
      if connected {
        switch person {
        case .signedOut: await disconnectMenuBar(thenConnect: false)
        case .signedIn(let email) where me != nil && email.lowercased() != me?.email.lowercased():
          await disconnectMenuBar(thenConnect: true)
        default: break
        }
      }
      else if case .signedIn = person, connectAfterSignIn {
        connectAfterSignIn = false
        connect()
        return
      }
      if recheckWeb { pageChanged() }
    }
  }

  /// The window's person signed out (or changed): the menu bar forgets its access and revokes it, and asks for its own
  /// again once someone signs in.
  private func disconnectMenuBar(thenConnect: Bool) async {
    guard connected else { return }
    clear()
    connected = false
    connectAfterSignIn = true
    if !(await session.signOut()) { message = L.keychainKept }
    if thenConnect { pageChanged() }
  }

  /// Gives the menu bar its access: the installation's consent page, in the window. Signed out on the web, the window
  /// shows its sign-in page first and the consent follows.
  func connect() {
    guard installation != nil, !connecting else { return }
    window.show()
    message = nil
    connecting = true
    let mine = epoch
    Task {
      let generation = await session.currentGeneration // a sign-out from here on wins over this connection
      defer { if mine == epoch { connecting = false } }
      guard await web.signedInOnWeb(), mine == epoch else {
        guard mine == epoch else { return }
        connectAfterSignIn = true
        message = L.signInFirst
        web.goHome()
        return
      }
      do {
        let credentials = try await web.authorize(transport: transport)
        guard mine == epoch else { return } // signed out or moved on meanwhile: that access is not kept
        if let credentials, credentials.installation == installation { await signIn(with: credentials, ifStill: generation) }
        else { message = L.menuBarNotConnected }
      }
      catch {
        guard mine == epoch else { return } // an earlier connection's failure says nothing about this one
        switch error {
        case SignInError.oauthOff: oauthOff = true; settings.show()
        case SignInError.denied: message = L.denied
        case SignInError.expired: message = L.expired
        default: message = L.unreachable
        }
      }
    }
  }

  /// A personal token typed in Configuració (where OAuth is off).
  func signIn(withToken token: String) async {
    guard let installation else { return }
    let generation = await session.currentGeneration
    await signIn(with: Credentials(installation: installation, kind: .personalToken, accessToken: token), ifStill: generation)
  }

  /// Keeps the access only if nothing changed since `generation` (the Session checks it where it saves, so a sign-out
  /// that ran first is never undone), and only for the installation still open.
  private func signIn(with credentials: Credentials, ifStill generation: Int) async {
    let mine = epoch
    do {
      guard credentials.installation == installation,
            try await session.signIn(credentials, ifStill: generation), mine == epoch else { return }
      clear()
      connected = true
      oauthOff = false
      await refresh()
    }
    catch { if mine == epoch { message = L.unreachable } }
  }

  /// Signs out of everything: the menu bar forgets its access at once (the server is told afterwards), the window signs
  /// out of the web and forgets its cookies, and the app asks for an installation again.
  func signOut() async {
    guard installation != nil, !signingOut else { return }
    signingOut = true
    defer { signingOut = false }
    epoch += 1
    clear()
    connected = false
    connecting = false // an older connection still on its way ends on its own, and changes nothing
    connectAfterSignIn = false
    oauthOff = false
    installation = nil
    UserDefaults.standard.removeObject(forKey: Self.installationKey)
    // The Keychain is forgotten first (the server is told afterwards), without waiting for the web's sign-out.
    let keychain = Task { await session.signOut() }
    await web.signOut()
    if !(await keychain.value) { message = L.keychainKept }
  }

  /// Forgets what the previous connection showed; answers still on their way for it are ignored.
  private func clear() {
    capture.close() // a draft typed for one connection is never sent to another
    revision += 1
    me = nil
    timer = nil
    next = nil
    nextReadAt = nil
    message = nil
    messageFromRead = false
  }

  // MARK: Open at login (SMAppService)

  var launchAtLogin: Bool {
    get { SMAppService.mainApp.status == .enabled }
    set {
      do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
      catch { message = L.launchNeedsApproval }
    }
  }

  var launchNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
}
