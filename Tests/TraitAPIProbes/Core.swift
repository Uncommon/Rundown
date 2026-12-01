// Experimental signatures for T0. This module has no Testing dependency.
public protocol Trait: Sendable {}

public struct Context: Sendable {
  public let path: [String]

  public init(path: [String]) {
    self.path = path
  }
}

public struct Metadata: Sendable {
  public let comments: [String]

  public init(comments: [String]) {
    self.comments = comments
  }
}

public protocol MetadataTrait: Trait {
  var traitMetadata: Metadata { get }
}

public protocol AsyncConditionTrait: Trait {
  func evaluate() async throws -> Bool
}

public protocol SyncConditionTrait: AsyncConditionTrait {
  func evaluateSynchronously() throws -> Bool
}

public extension SyncConditionTrait {
  func evaluate() async throws -> Bool {
    try evaluateSynchronously()
  }
}

public struct SyncCondition: SyncConditionTrait {
  private let predicate: @Sendable () throws -> Bool

  public init(_ predicate: @escaping @Sendable () throws -> Bool) {
    self.predicate = predicate
  }

  public func evaluateSynchronously() throws -> Bool {
    try predicate()
  }
}

public struct AsyncCondition: AsyncConditionTrait {
  private let predicate: @Sendable () async throws -> Bool

  public init(_ predicate: @escaping @Sendable () async throws -> Bool) {
    self.predicate = predicate
  }

  public func evaluate() async throws -> Bool {
    try await predicate()
  }
}

public extension Trait where Self == SyncCondition {
  static func enabled(if predicate: @autoclosure @escaping @Sendable () throws -> Bool) -> Self {
    .init(predicate)
  }

  static var disabled: Self { .init { false } }
}

public extension Trait where Self == AsyncCondition {
  static func enabled(_ predicate: @escaping @Sendable () async throws -> Bool) -> Self {
    .init(predicate)
  }
}

public typealias SyncBody = @Sendable () throws -> Void
public typealias AsyncBody = @Sendable () async throws -> Void
public typealias SyncMainBody = @MainActor @Sendable () throws -> Void
public typealias AsyncMainBody = @MainActor @Sendable () async throws -> Void

// Independent capabilities avoid promising that a sync wrapper can wrap async
// work, or that a nonisolated wrapper preserves main-actor isolation.
public protocol SyncScopeTrait: Trait {
  func provideScope(for context: Context, performing body: SyncBody) throws
}

public protocol AsyncScopeTrait: Trait {
  func provideScope(for context: Context, performing body: AsyncBody) async throws
}

public protocol SyncMainScopeTrait: Trait {
  @MainActor
  func provideScope(for context: Context, performing body: SyncMainBody) throws
}

public protocol AsyncMainScopeTrait: Trait {
  @MainActor
  func provideScope(for context: Context, performing body: AsyncMainBody) async throws
}

public struct SyncScope: SyncScopeTrait {
  public init() {}

  public func provideScope(for context: Context, performing body: SyncBody) throws {
    try body()
  }
}

public struct AsyncScope: AsyncScopeTrait {
  public init() {}

  public func provideScope(for context: Context, performing body: AsyncBody) async throws {
    try await body()
  }
}

public struct SyncMainScope: SyncMainScopeTrait {
  public init() {}

  @MainActor
  public func provideScope(for context: Context, performing body: SyncMainBody) throws {
    try body()
  }
}

public struct AsyncMainScope: AsyncMainScopeTrait {
  public init() {}

  @MainActor
  public func provideScope(for context: Context, performing body: AsyncMainBody) async throws {
    try await body()
  }
}

public enum Execution: Equatable, Sendable {
  case sync, async
}

// Match the shape of the DSL's sync/async body overloads. These do not run a
// spec; their return values let the client verify which overload was chosen.
public func example(_ traits: any Trait..., body: SyncBody) -> Execution { .sync }

@_disfavoredOverload
public func example(_ traits: any Trait..., body: AsyncBody) -> Execution { .async }

public func requiringSync(_ condition: any SyncConditionTrait) throws -> Bool {
  try condition.evaluateSynchronously()
}
