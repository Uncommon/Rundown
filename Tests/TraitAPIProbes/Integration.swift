import TraitProbeCore
import Testing

extension Testing.ConditionTrait: TraitProbeCore.Trait, TraitProbeCore.AsyncConditionTrait,
                                 TraitProbeCore.MetadataTrait, TraitProbeCore.GroupTrait {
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
                               TraitProbeCore.SyncConditionTrait, TraitProbeCore.MetadataTrait,
                               TraitProbeCore.GroupTrait {
  public init() {}

  public var isRecursive: Bool { true }

  // Testing's default comments and Rundown's metadata accessor coexist.
  public var traitMetadata: TraitMetadata { .init(comments: ["shared condition"]) }

  public func evaluateSynchronously() throws -> Bool { true }
}

// Also exercise Testing's default inheritance witness, not just concrete
// built-ins or custom types that explicitly implement isRecursive.
public struct SharedDefaultGroup: Testing.SuiteTrait, TraitProbeCore.GroupTrait {
  public init() {}
}

public enum Environment {
  // Construct the storage directly so the probe needs no macro plugin.
  public static let binding = TaskLocal(wrappedValue: false)
  public static var isBound: Bool { binding.get() }
}

public struct SharedScope: Testing.TestTrait, Testing.SuiteTrait, Testing.TestScoping,
                           TraitProbeCore.AsyncScopeTrait, TraitProbeCore.GroupTrait {
  public init() {}

  public var isRecursive: Bool { true }

  public func provideScope(for context: TraitContext, performing body: AsyncBody) async throws {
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

// Checked conversion for already-erased values. Acceptance guarantees only a
// native marker conformance; applicability/call-type preflight remains separate.
public struct UnsupportedTestingTraits: Error {
  public let positions: [Int]
  public let typeNames: [String]
}

public func checkedTraits(_ traits: [any Testing.Trait]) throws -> [any TraitProbeCore.Trait] {
  var converted: [any TraitProbeCore.Trait] = []
  var positions: [Int] = []
  var typeNames: [String] = []
  for (index, trait) in traits.enumerated() {
    guard let native = trait as? any TraitProbeCore.Trait
    else {
      positions.append(index)
      typeNames.append(String(reflecting: type(of: trait)))
      continue
    }
    converted.append(native)
  }
  guard positions.isEmpty
  else { throw UnsupportedTestingTraits(positions: positions, typeNames: typeNames) }
  return converted
}
