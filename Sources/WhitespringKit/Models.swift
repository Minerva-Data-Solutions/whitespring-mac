// The parts of Whitespring's API (`/api/v1`) the app reads. Field names match the server's JSON; anything the app
// does not use is left out (decoding ignores unknown fields).
import Foundation

/// The person signed in (`GET /me`).
public struct Me: Codable, Sendable, Equatable {
  public let id: String
  public let name: String
  public let email: String
  public let role: String
  public let kind: String
}

/// One session of the timer (`TimeEntry`). `endedAt` is nil while it runs.
public struct TimeEntry: Codable, Sendable, Equatable {
  public let id: String
  public let taskId: String?
  public let taskTitle: String?
  public let projectName: String?
  public let startedAt: Date
  public let endedAt: Date?
}

/// `GET /timer`: the open session (if any), the last one, and the server's clock at that moment.
public struct TimerState: Codable, Sendable, Equatable {
  public let current: TimeEntry?
  public let last: TimeEntry?
  public let serverNow: Date
}

/// `POST /timer/stop`.
public struct TimerStopped: Codable, Sendable, Equatable {
  public let stopped: TimeEntry?
}

/// A task the server suggests (`GET /assist/next-task`).
public struct SuggestedTask: Codable, Sendable, Equatable, Identifiable {
  public let id: String
  public let title: String
  public let projectName: String
  public let dueDate: String?
}

/// `GET /assist/next-task`: what to do now, and other candidates.
public struct NextTask: Codable, Sendable, Equatable {
  public let task: SuggestedTask?
  public let alternatives: [SuggestedTask]
}

/// `POST /quick-items` answers the item it added.
public struct QuickItem: Codable, Sendable, Equatable {
  public let id: String
  public let title: String
}
