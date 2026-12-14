import Foundation

/// An async-only condition cannot be evaluated by a synchronous run.
public struct AsynchronousConditionError: Error, CustomStringConvertible, LocalizedError {
  /// The containing groups followed by the condition's target.
  public let path: [String]

  public var description: String {
    "Asynchronous condition at \"\(path.joined(separator: ", "))\" cannot be evaluated in a synchronous run. "
      + "Use a synchronous condition or run the spec asynchronously."
  }

  public var errorDescription: String? { description }
}
