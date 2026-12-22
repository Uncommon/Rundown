import Foundation

/// A selected scope cannot wrap its element in the current run.
public struct IncompatibleScopeError: Error, CustomStringConvertible, LocalizedError {
  public let path: [String]
  public let reason: String

  public var description: String {
    "Incompatible scope at \"\(path.joined(separator: ", "))\": \(reason)"
  }

  public var errorDescription: String? { description }
}
