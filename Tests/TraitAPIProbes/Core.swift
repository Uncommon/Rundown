// Factory and body-overload sketches. The condition/metadata protocols are
// compiled directly from production sources into this fixture module.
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
