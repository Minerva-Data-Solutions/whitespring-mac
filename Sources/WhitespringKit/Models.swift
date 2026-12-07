// The parts of Whitespring's API (`/api/v1`) the app reads, and only the fields it uses: decoding ignores the rest, so
// the server can add fields without breaking the app.
import Foundation

/// The person signed in (`GET /me`).
public struct Me: Decodable, Sendable, Equatable {
  public let name: String
  public let email: String
}

/// The open session of the timer.
public struct TimeEntry: Decodable, Sendable, Equatable {
  public let taskId: String?
  public let taskTitle: String?
  public let projectName: String?
  public let startedAt: Date
}

/// `GET /timer`: the open session (if any) and the server's clock at that moment.
public struct TimerState: Decodable, Sendable, Equatable {
  public let current: TimeEntry?
  public let serverNow: Date
}

/// A task the server suggests (`GET /assist/next-task`).
public struct SuggestedTask: Decodable, Sendable, Equatable, Identifiable {
  public let id: String
  public let title: String
  public let projectName: String
}

/// `GET /assist/next-task`: what to do now, and other candidates.
public struct NextTask: Decodable, Sendable, Equatable {
  public let task: SuggestedTask?
  public let alternatives: [SuggestedTask]
}

/// An action's answer the app does not need: it reads `GET /timer` again right after.
public struct Done: Decodable, Sendable {}
