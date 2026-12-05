import TraitProbeCore
import Testing

extension Testing.ConditionTrait: TraitProbeCore.Trait, TraitProbeCore.AsyncConditionTrait,
                                 TraitProbeCore.MetadataTrait {
  public var traitMetadata: TraitMetadata {
    #if compiler(>=6.3)
    let filePath = sourceLocation.filePath
    #else
    let filePath = sourceLocation._filePath
    #endif
    return .init(comments: comments.map(\.rawValue),
                 sourceLocation: .init(fileID: sourceLocation.fileID, filePath: filePath,
                                       line: sourceLocation.line, column: sourceLocation.column))
  }
}

public struct SharedCondition: Testing.TestTrait, Testing.SuiteTrait,
                               TraitProbeCore.SyncConditionTrait, TraitProbeCore.MetadataTrait {
  public init() {}

  // Testing's default comments and Rundown's metadata accessor coexist.
  public var traitMetadata: TraitMetadata { .init(comments: ["shared condition"]) }

  public func evaluateSynchronously() throws -> Bool { true }
}

public enum Environment {
  // Construct the storage directly so the probe needs no macro plugin.
  public static let binding = TaskLocal(wrappedValue: false)
  public static var isBound: Bool { binding.get() }
}

public struct SharedScope: Testing.TestTrait, Testing.SuiteTrait, Testing.TestScoping,
                           TraitProbeCore.AsyncScopeTrait {
  public init() {}

  public func provideScope(performing body: AsyncBody) async throws {
    try await withBinding(performing: body)
  }

  public func provideScope(for test: Testing.Test, testCase: Testing.Test.Case?,
                           performing body: @Sendable () async throws -> Void) async throws {
    try await withBinding(performing: body)
  }

  private func withBinding(performing body: AsyncBody) async throws {
    try await Environment.binding.withValue(true) {
      try await body()
    }
  }
}

public extension Testing.Trait where Self == Testing.ConditionTrait {
  static var requiresService: Self {
    .enabled(if: true,
             sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  }
}
