import Foundation

/// A scope returned without invoking its lifecycle callback, or invoked it more than once.
public struct ScopeBodyCallError: Error, CustomStringConvertible, LocalizedError {
  public enum Reason: Sendable {
    case notCalled, calledMoreThanOnce
  }

  public let path: [String]
  public let reason: Reason

  public var description: String {
    let problem: String

    switch reason {
      case .notCalled: problem = "returned without invoking its lifecycle callback"
      case .calledMoreThanOnce: problem = "invoked its lifecycle callback more than once"
    }
    return "Scope at \"\(path.joined(separator: ", "))\" \(problem)."
  }

  public var errorDescription: String? { description }
}
