// What the menu shows and does. The server holds the truth: the app reads the timer every 30 s, when the Mac wakes and
// right after each action, and never changes anything on its own while offline.
import AppKit
import Observation
import ServiceManagement
import WhitespringKit

@MainActor
@Observable
final class AppModel {
  // Connection
  private(set) var installation: Installation?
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
    didSet { UserDefaults.standard.set(shortcut.id, forKey: "shortcut"); registerShortcut() }
  }

  let transport: Transport = URLSessionTransport()
  private let session: Session
  private let api: APIClient
  private var poller: Timer?
  /// Set when the message came from a background read, so the next good read can clear it.
  private var messageFromRead = false
  @ObservationIgnored private(set) lazy var capture = QuickCaptureController(model: self)

  init() {
    session = Session(store: KeychainStore(), transport: transport)
    api = APIClient(session: session, transport: transport)
    shortcut = ShortcutChoice.with(id: UserDefaults.standard.string(forKey: "shortcut"))
    Task { await start() }
  }

  // MARK: What the menu bar shows

  var signedIn: Bool { installation != nil }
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
    installation = await session.installation
    registerShortcut()
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshSoon() }
    }
    poller = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshSoon() }
    }
    poller?.tolerance = 5 // let macOS group the wake-ups (battery)
    await refresh()
  }

  private func registerShortcut() {
    Hotkey.shared.register(shortcut) { [weak self] in self?.capture.show() }
  }

  func refreshSoon() { Task { await refresh() } }

  func refresh() async {
    guard installation != nil else { return }
    do {
      let t = try await api.timer()
      timer = t
      readAt = Date()
      offline = false
      if messageFromRead { message = nil; messageFromRead = false }
      if me == nil { me = try await api.me() }
      if nextReadAt.map({ Date().timeIntervalSince($0) > 120 }) ?? true {
        next = try await api.nextTask()
        nextReadAt = Date()
      }
    }
    catch { handle(error, fromRead: true) }
  }

  // MARK: Actions

  func stop() { act { try await self.api.stop() } }
  func start(_ task: SuggestedTask) {
    act { if self.running == nil { try await self.api.start(taskId: task.id) } else { try await self.api.switchTo(taskId: task.id) } }
  }

  /// Adds to today's quick list; true when it was added.
  func addQuickItem(_ title: String) async -> Bool {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return false }
    do { try await api.addQuickItem(title: t, day: Format.civilDay(Date())); return true }
    catch { handle(error); return false }
  }

  func openWeb() {
    guard let url = installation?.today else { return }
    NSWorkspace.shared.open(url)
  }

  private func act(_ work: @escaping () async throws -> Void) {
    guard !busy else { return }
    busy = true
    message = nil
    messageFromRead = false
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
    case APIError.offline: offline = true
    case APIError.signedOut:
      installation = nil
      me = nil
      timer = nil
      next = nil
      message = L.expired
    case APIError.server(let code, _): offline = false; message = L.errorText(code)
    default: message = L.unreachable
    }
  }

  // MARK: Signing in and out

  func signIn(with credentials: Credentials) async {
    do {
      try await session.signIn(credentials)
      installation = credentials.installation
      me = nil
      nextReadAt = nil
      message = nil
      await refresh()
    }
    catch { message = L.unreachable }
  }

  func signOut() async {
    await session.signOut()
    installation = nil
    me = nil
    timer = nil
    next = nil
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
