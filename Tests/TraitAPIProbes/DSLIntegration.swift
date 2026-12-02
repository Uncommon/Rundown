// Temporary bridge into the unchanged, built Rundown DSL. No production
// conformance is installed; this module is emitted only into the probe scratch.
import Rundown
import Testing
import TraitProbeCore
import TraitProbeIntegration

extension Testing.ConditionTrait: Rundown.Trait {}
extension TraitProbeIntegration.SharedCondition: Rundown.Trait {}
extension TraitProbeIntegration.SharedScope: Rundown.Trait {}

public struct DSLCondition: Rundown.Trait, TraitProbeCore.SyncConditionTrait {
  private let predicate: @Sendable () throws -> Bool

  public init(_ predicate: @escaping @Sendable () throws -> Bool) {
    self.predicate = predicate
  }

  public func evaluateSynchronously() throws -> Bool { try predicate() }
}

public struct DSLAsyncCondition: Rundown.Trait, TraitProbeCore.AsyncConditionTrait {
  private let predicate: @Sendable () async throws -> Bool

  public init(_ predicate: @escaping @Sendable () async throws -> Bool) {
    self.predicate = predicate
  }

  public func evaluate() async throws -> Bool { try await predicate() }
}

public extension Rundown.Trait where Self == DSLCondition {
  static func enabled(if predicate: @autoclosure @escaping @Sendable () throws -> Bool) -> Self {
    .init(predicate)
  }
}

public extension Rundown.Trait where Self == DSLAsyncCondition {
  static func enabled(_ predicate: @escaping @Sendable () async throws -> Bool) -> Self {
    .init(predicate)
  }
}
