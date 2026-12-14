/// A synchronous condition and its declaration metadata.
public struct SyncCondition: SyncConditionTrait, MetadataTrait {
  private let predicate: @Sendable () throws -> Bool
  public let traitMetadata: TraitMetadata

  init(_ predicate: @escaping @Sendable () throws -> Bool,
       reason: String?, location: DeclarationLocation) {
    self.predicate = predicate
    traitMetadata = .init(comments: reason.map { [$0] } ?? [], sourceLocation: location)
  }

  public func evaluateSynchronously() throws -> Bool {
    try predicate()
  }
}

/// An asynchronous condition and its declaration metadata.
public struct AsyncCondition: AsyncConditionTrait, MetadataTrait {
  private let predicate: @Sendable () async throws -> Bool
  public let traitMetadata: TraitMetadata

  init(_ predicate: @escaping @Sendable () async throws -> Bool,
       reason: String?, location: DeclarationLocation) {
    self.predicate = predicate
    traitMetadata = .init(comments: reason.map { [$0] } ?? [], sourceLocation: location)
  }

  public func evaluate() async throws -> Bool {
    try await predicate()
  }
}

public extension Trait where Self == SyncCondition {
  /// Creates a condition that permits execution when the expression is true.
  /// The expression is evaluated only when the condition is evaluated.
  static func enabled(if condition: @autoclosure @escaping @Sendable () throws -> Bool,
                      _ reason: String? = nil,
                      fileID: String = #fileID,
                      filePath: String = #filePath,
                      line: Int = #line,
                      column: Int = #column) -> Self {
    .init(condition, reason: reason,
          location: .init(fileID: fileID, filePath: filePath, line: line, column: column))
  }

  /// Creates a condition that always disables its target.
  static func disabled(_ reason: String? = nil,
                       fileID: String = #fileID,
                       filePath: String = #filePath,
                       line: Int = #line,
                       column: Int = #column) -> Self {
    .init({ false }, reason: reason,
          location: .init(fileID: fileID, filePath: filePath, line: line, column: column))
  }

  /// Creates a condition that permits execution when the expression is false.
  /// The expression is evaluated only when the condition is evaluated.
  static func disabled(if condition: @autoclosure @escaping @Sendable () throws -> Bool,
                       _ reason: String? = nil,
                       fileID: String = #fileID,
                       filePath: String = #filePath,
                       line: Int = #line,
                       column: Int = #column) -> Self {
    .init({ try !condition() }, reason: reason,
          location: .init(fileID: fileID, filePath: filePath, line: line, column: column))
  }
}

public extension Trait where Self == AsyncCondition {
  /// Creates a condition that permits execution when the closure returns true.
  /// The closure is called only when the condition is evaluated.
  static func enabled(_ reason: String? = nil,
                      fileID: String = #fileID,
                      filePath: String = #filePath,
                      line: Int = #line,
                      column: Int = #column,
                      _ condition: @escaping @Sendable () async throws -> Bool) -> Self {
    .init(condition, reason: reason,
          location: .init(fileID: fileID, filePath: filePath, line: line, column: column))
  }

  /// Creates a condition that permits execution when the closure returns false.
  /// The closure is called only when the condition is evaluated.
  static func disabled(_ reason: String? = nil,
                       fileID: String = #fileID,
                       filePath: String = #filePath,
                       line: Int = #line,
                       column: Int = #column,
                       _ condition: @escaping @Sendable () async throws -> Bool) -> Self {
    .init({ try await !condition() }, reason: reason,
          location: .init(fileID: fileID, filePath: filePath, line: line, column: column))
  }
}
