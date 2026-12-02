// Experimental signatures for T0. This module has no Testing dependency.
import Foundation

public protocol Trait: Sendable {}

// Preserve the existing marker's broad meaning: TestExample includes groups.
public protocol ExampleTrait: Trait {}

public struct DeclarationLocation: Sendable, Equatable {
  public let fileID: String
  public let filePath: String
  public let line: Int
  public let column: Int

  public init(fileID: String, filePath: String, line: Int, column: Int) {
    self.fileID = fileID
    self.filePath = filePath
    self.line = line
    self.column = column
  }
}

public struct TraitElement: Sendable {
  public enum HookKind: Hashable, Sendable {
    case beforeAll, aroundEach, beforeEach, afterEach
    case aroundEachPeer, beforeEachPeer, afterEachPeer, afterAll
  }

  public enum Kind: Hashable, Sendable {
    case group, example, hook(HookKind)
  }

  public struct ID: Hashable, Sendable {
    // Opaque outside the module; never derive identity from description text.
    let runID: UUID
    let position: [Position]
  }

  enum Position: Hashable, Sendable {
    case child(Int)
    case hook(HookKind, Int)
  }

  public let id: ID
  public let kind: Kind
  public let name: String
  public let path: [String]
  public let declarationLocation: DeclarationLocation?
}

public struct TraitAttachment: Sendable {
  public struct ID: Hashable, Sendable {
    let elementID: TraitElement.ID
    let ordinal: Int
  }

  public let id: ID
  public let trait: any Trait
  public let origin: TraitElement
  public let ordinal: Int
}

public struct TraitContext: Sendable {
  public enum Execution: Sendable { case sync, async }
  public enum Isolation: Sendable { case nonisolated, mainActor }

  public struct InvocationID: Hashable, Sendable {
    let elementID: TraitElement.ID
    let lifecycleElementID: TraitElement.ID
  }

  public let element: TraitElement
  public let lifecycleElement: TraitElement
  public let path: [String]
  public let execution: Execution
  public let isolation: Isolation
  public let attachment: TraitAttachment
  public let declaredTraits: [TraitAttachment]
  public let effectiveTraits: [TraitAttachment]

  public var invocationID: InvocationID {
    .init(elementID: element.id, lifecycleElementID: lifecycleElement.id)
  }

  public var isInherited: Bool { attachment.origin.id != element.id }
}

public struct TraitTargets: OptionSet, Sendable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) { self.rawValue = rawValue }

  public static let groups = Self(rawValue: 1 << 0)
  public static let examples = Self(rawValue: 1 << 1)
  public static let hooks = Self(rawValue: 1 << 2)
  public static let all: Self = [.groups, .examples, .hooks]

  public func contains(_ kind: TraitElement.Kind) -> Bool {
    switch kind {
      case .group: contains(.groups)
      case .example: contains(.examples)
      case .hook: contains(.hooks)
    }
  }
}

public protocol TraitApplicability: Trait {
  var traitTargets: TraitTargets { get }
}

public protocol GroupTrait: Trait {
  var isRecursive: Bool { get }
}

public struct TraitMetadata: Sendable {
  public let comments: [String]
  public let sourceLocation: DeclarationLocation?

  public init(comments: [String] = [], sourceLocation: DeclarationLocation? = nil) {
    self.comments = comments
    self.sourceLocation = sourceLocation
  }
}

public protocol MetadataTrait: Trait {
  var traitMetadata: TraitMetadata { get }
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
public protocol ScopeTrait: Trait {
  func providesScope(for context: TraitContext) -> Bool
}

public extension ScopeTrait {
  func providesScope(for context: TraitContext) -> Bool {
    let recursive = (self as? any GroupTrait)?.isRecursive ?? false
    if !context.isInherited {
      return context.element.kind != .group || !recursive
    }
    return recursive && context.element.kind == .example
  }
}

public protocol SyncScopeTrait: ScopeTrait {
  func provideScope(for context: TraitContext, performing body: SyncBody) throws
}

public protocol AsyncScopeTrait: ScopeTrait {
  func provideScope(for context: TraitContext, performing body: AsyncBody) async throws
}

public protocol SyncMainScopeTrait: ScopeTrait {
  @MainActor
  func provideScope(for context: TraitContext, performing body: SyncMainBody) throws
}

public protocol AsyncMainScopeTrait: ScopeTrait {
  @MainActor
  func provideScope(for context: TraitContext, performing body: AsyncMainBody) async throws
}

public struct SyncScope: SyncScopeTrait {
  public init() {}

  public func provideScope(for context: TraitContext, performing body: SyncBody) throws {
    try body()
  }
}

public struct AsyncScope: AsyncScopeTrait {
  public init() {}

  public func provideScope(for context: TraitContext, performing body: AsyncBody) async throws {
    try await body()
  }
}

public struct SyncMainScope: SyncMainScopeTrait {
  public init() {}

  @MainActor
  public func provideScope(for context: TraitContext, performing body: SyncMainBody) throws {
    try body()
  }
}

public struct AsyncMainScope: AsyncMainScopeTrait {
  public init() {}

  @MainActor
  public func provideScope(for context: TraitContext, performing body: AsyncMainBody) async throws {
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

// Fixture construction only; these functions are not proposed public API.
// Contexts contain snapshots, not a resolver or a trait execution engine.
public func makeProbeContexts(for trait: any Trait) -> [TraitContext] {
  let runID = UUID()
  let root = TraitElement(id: .init(runID: runID, position: []), kind: .group,
                          name: "root", path: ["root"], declarationLocation: nil)
  let attachment = TraitAttachment(id: .init(elementID: root.id, ordinal: 0),
                                   trait: trait, origin: root, ordinal: 0)
  func context(_ element: TraitElement, lifecycle: TraitElement,
               attachment: TraitAttachment, local: Bool) -> TraitContext {
    .init(element: element, lifecycleElement: lifecycle,
          path: element.kind == .example || element.kind == .group ? element.path : lifecycle.path + [element.name],
          execution: .sync, isolation: .nonisolated, attachment: attachment,
          declaredTraits: local ? [attachment] : [], effectiveTraits: [attachment])
  }
  let examples = (0..<2).map { index in
    TraitElement(id: .init(runID: runID, position: [.child(index)]), kind: .example,
                 name: "same name", path: ["root", "same name"], declarationLocation: nil)
  }
  let hook = TraitElement(id: .init(runID: runID, position: [.hook(.beforeEach, 0)]),
                          kind: .hook(.beforeEach), name: "before each", path: ["root", "before each"],
                          declarationLocation: nil)
  let hookAttachment = TraitAttachment(id: .init(elementID: hook.id, ordinal: 0),
                                       trait: trait, origin: hook, ordinal: 0)
  return [context(root, lifecycle: root, attachment: attachment, local: true)] +
    examples.map { context($0, lifecycle: $0, attachment: attachment, local: false) } +
    examples.map { context(hook, lifecycle: $0, attachment: hookAttachment, local: true) }
}

public func probeApplicability(_ trait: any Trait, to kind: TraitElement.Kind) -> Bool {
  ((trait as? any TraitApplicability)?.traitTargets ?? .all).contains(kind)
}
