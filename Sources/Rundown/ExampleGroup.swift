public struct ExampleGroup<Call: CallType>: TestExample {
  typealias BeforeAll = TestHook<BeforeAllPhase, Call>
  typealias BeforeEach = TestHook<BeforeEachPhase, Call>
  typealias AfterEach = TestHook<AfterEachPhase, Call>
  typealias BeforeEachPeer = TestHook<BeforeEachPeerPhase, Call>
  typealias AfterEachPeer = TestHook<AfterEachPeerPhase, Call>
  typealias AfterAll = TestHook<AfterAllPhase, Call>

  public let description: String
  public let traits: [any Trait]
  let beforeAllHooks: [BeforeAll]
  let aroundEachHooks: [AroundEach<Call>]
  let beforeEachHooks: [BeforeEach]
  let afterEachHooks: [AfterEach]
  let aroundEachPeerHooks: [AroundEachPeer<Call>]
  let beforeEachPeerHooks: [BeforeEachPeer]
  let afterEachPeerHooks: [AfterEachPeer]
  let afterAllHooks: [AfterAll]
  let elements: [any TestExample]
  /// Tags requested for selection, or `nil` to leave the group unfiltered.
  private(set) var tagFilter: Set<SpecTag>?
  
  public var isDeepFocused: Bool {
    !isExcluded && (isFocused || elements.contains(where: \.isDeepFocused))
  }

  public init(_ description: String,
              _ traits: (any Trait)...,
              @ExampleBuilder<Call> builder: () -> ExampleGroup<Call>) {
    self.init(description, traits, builder: builder)
  }

  public init(_ description: String,
              _ traits: [any Trait],
              @ExampleBuilder<Call> builder: () -> ExampleGroup<Call>)
  {
    let builtGroup = builder()
    
    self.description = description
    self.traits = traits
    self.beforeAllHooks = builtGroup.beforeAllHooks
    self.aroundEachHooks = builtGroup.aroundEachHooks
    self.beforeEachHooks = builtGroup.beforeEachHooks
    self.afterEachHooks = builtGroup.afterEachHooks
    self.aroundEachPeerHooks = builtGroup.aroundEachPeerHooks
    self.beforeEachPeerHooks = builtGroup.beforeEachPeerHooks
    self.afterEachPeerHooks = builtGroup.afterEachPeerHooks
    self.afterAllHooks = builtGroup.afterAllHooks
    self.elements = builtGroup.elements
    self.tagFilter = builtGroup.tagFilter
  }

  init(description: String,
       traits: [any Trait],
       beforeAll: [BeforeAll],
       aroundEach: [AroundEach<Call>] = [],
       beforeEach: [BeforeEach] = [],
       afterEach: [AfterEach] = [],
       aroundEachPeer: [AroundEachPeer<Call>],
       beforeEachPeer: [BeforeEachPeer],
       afterEachPeer: [AfterEachPeer],
       afterAll: [AfterAll],
       elements: [any TestExample]) {
    self.description = description
    self.traits = traits
    self.beforeAllHooks = beforeAll
    self.aroundEachHooks = aroundEach
    self.beforeEachHooks = beforeEach
    self.afterEachHooks = afterEach
    self.aroundEachPeerHooks = aroundEachPeer
    self.beforeEachPeerHooks = beforeEachPeer
    self.afterEachPeerHooks = afterEachPeer
    self.afterAllHooks = afterAll
    self.elements = elements
  }
  
  /// Returns the group with a different name
  public func named(_ name: String) -> Self {
    var group = Self.init(description: name,
                          traits: traits,
                          beforeAll: beforeAllHooks,
                          aroundEach: aroundEachHooks,
                          beforeEach: beforeEachHooks,
                          afterEach: afterEachHooks,
                          aroundEachPeer: aroundEachPeerHooks,
                          beforeEachPeer: beforeEachPeerHooks,
                          afterEachPeer: afterEachPeerHooks,
                          afterAll: afterAllHooks,
                          elements: elements)
    group.tagFilter = tagFilter
    return group
  }

  /// Returns a copy that selects only examples matching any of `tags`.
  ///
  /// Tags on enclosing groups apply to their descendant examples.
  /// Focus and exclusion still apply, and hooks run only for retained lifecycles.
  /// An empty set selects no examples. Calling this again replaces the filter.
  /// Filters on nested groups must also match.
  public func withTagFilter(_ tags: Set<SpecTag>) -> Self {
    var group = self
    group.tagFilter = tags
    return group
  }

  /// Returns a copy selecting examples matching any of the supplied tag values.
  /// Converts mixed tag types to native identities using the same selection
  /// rules as the set overload. An empty array selects no examples.
  @_disfavoredOverload
  public func withTagFilter(_ tags: [any SpecTagConvertible]) -> Self {
    withTagFilter(Set(tags.map(\.specTag)))
  }
  
  @DeAsyncRD
  public func run() async throws where Call == AsyncCall {
    try await ExampleRunner.run(self)
  }
  
  @DeAsyncRD @MainActor
  public func run() async throws where Call == AsyncMainCall {
    try await ExampleRunner.run(self)
  }
}

extension ExampleGroup where Call == AsyncCall {
  /// Converts a group that was built with sync elements into an async group.
  ///
  /// - Throws: `SynchronousAroundHookError` if this group or a nested group
  ///   declares an `aroundEach` or `aroundEachPeer` hook, including excluded
  ///   hooks. Sync wrappers cannot wrap async callbacks. Define an async helper
  ///   group with async wrappers instead, or run the original group synchronously.
  public init(fromSync other: ExampleGroup<SyncCall>) throws {
    if let conflict = other.node.firstSynchronousAroundHook(includingUnselected: true) {
      throw conflict.error
    }
    self.description = other.description
    self.traits = other.traits
    self.beforeAllHooks = other.beforeAllHooks.map { .init(fromSync: $0) }
    self.aroundEachHooks = []
    self.beforeEachHooks = other.beforeEachHooks.map { .init(fromSync: $0) }
    self.afterEachHooks = other.afterEachHooks.map { .init(fromSync: $0) }
    self.aroundEachPeerHooks = []
    self.beforeEachPeerHooks = other.beforeEachPeerHooks.map { .init(fromSync: $0) }
    self.afterEachPeerHooks = other.afterEachPeerHooks.map { .init(fromSync: $0) }
    self.afterAllHooks = other.afterAllHooks.map { .init(fromSync: $0) }
    // Async traversal can execute sync children without changing their call
    // types. Keep their original declarations and closures intact.
    self.elements = other.elements
    self.tagFilter = other.tagFilter
  }
}

// Disfavored overload enables mixing sync and async elements in the same test
// without ambiguity.
@DeAsyncRD
@_disfavoredOverload
public func describe(_ description: String,
                     _ traits: (any Trait)...,
                     @ExampleBuilder<AsyncCall> builder: () -> ExampleGroup<AsyncCall>) -> ExampleGroup<AsyncCall> {
  .init(description, traits, builder: builder)
}

@DeAsyncRD
@_disfavoredOverload
public func context(_ description: String,
                    _ traits: (any Trait)...,
                    @ExampleBuilder<AsyncCall> builder: () -> ExampleGroup<AsyncCall>) -> ExampleGroup<AsyncCall> {
  .init(description, traits, builder: builder)
}
