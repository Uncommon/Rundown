// Body-overload sketches. Trait APIs and condition factories are compiled
// directly from production sources into this fixture module.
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
