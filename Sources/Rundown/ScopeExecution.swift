import os

/// Allows one callback invocation and remembers repeated attempts, including
/// attempts whose errors the caller catches. The lock protects concurrent calls
/// to the same callback; no user code runs while it is held.
private struct CallTracker: Sendable {
  // This lock supports Rundown's deployment targets; Swift's Mutex requires
  // newer OS versions.
  private let lock = OSAllocatedUnfairLock(initialState: (called: false, repeated: false))

  /// Returns true for the first call, and false for every later attempt.
  func begin() -> Bool {
    lock.withLock { state in
      guard !state.called
      else {
        state.repeated = true
        return false
      }
      state.called = true
      return true
    }
  }

  /// The contract violation so far, or nil if the callback was called once.
  /// A missing call is valid when scope entry throws.
  var violation: ScopeBodyCallError.Reason? {
    lock.withLock { $0.repeated ? .calledMoreThanOnce : ($0.called ? nil : .notCalled) }
  }
}

extension ExampleNode {
  /// Scope traits attached directly to this node, in declaration order,
  /// including duplicates.
  var scopeTraits: [any ScopeTrait] { traits.compactMap { $0 as? any ScopeTrait } }

  /// Runs `body` inside this element's scopes. Returns completion or a scope's
  /// recorded failure/skip outcome; errors the reporter propagates are thrown.
  /// Errors from `body` are rethrown without reporting again.
  /// `path` supplies the target path when its lifecycle has not entered it yet;
  /// the lifecycle body retains the caller's original path.
  @DeAsyncRD
  func withTraitScopes(_ reporter: any Reporter, path: [any TestElement]? = nil,
                       _ body: @Sendable () async throws -> Void) async throws -> Outcome {
    guard !scopeTraits.isEmpty
    else {
      try await body()
      return .completed
    }
    let originalPath = ExampleRunner.elementStack
    let scopePath = path ?? originalPath
    let context = TraitContext(node: self, path: scopePath.map(\.description))

    return try await ExampleRunner.$elementStack.withValue(scopePath) {
      try await runTraitScopes(scopeTraits[...], context, reporter) {
        try await ExampleRunner.$elementStack.withValue(originalPath) { try await body() }
      }
    }
  }

  @DeAsyncRD
  private func runTraitScopes(_ scopes: ArraySlice<any ScopeTrait>, _ context: TraitContext,
                              _ reporter: any Reporter,
                              _ body: @Sendable () async throws -> Void) async throws -> Outcome {
    // Scope entry may suspend. Recheck before another scope or the lifecycle
    // starts, while still allowing cleanup hooks and their scopes to enter.
    guard !reporter.shouldStop || isCleanupHook
    else { return .completed }
    guard let scope = scopes.first
    else {
      try await body()
      return .completed
    }

    let tracker = CallTracker()
    let innerThrew = Box(false)
    let outcome = Box(Outcome.completed)

    do {
      try await callScope(scope, context) {
        guard tracker.begin()
        else { throw ScopeBodyCallError(path: context.path, reason: .calledMoreThanOnce) }
        do { outcome.wrappedValue = try await runTraitScopes(scopes.dropFirst(), context, reporter, body) }
        catch {
          innerThrew.set()
          throw error
        }
      }
      if let reason = tracker.violation {
        throw ScopeBodyCallError(path: context.path, reason: reason)
      }
    }
    catch {
      let scopeError: any Error

      if tracker.violation == .calledMoreThanOnce {
        scopeError = ScopeBodyCallError(path: context.path, reason: .calledMoreThanOnce)
      }
      else {
        guard !innerThrew.wrappedValue
        else { throw error }
        scopeError = error
      }

      // Around-hook reporters append the hook name to the enclosing path.
      let reportingPath = isAroundHook ? Array(ExampleRunner.elementStack.dropLast()) : ExampleRunner.elementStack
      let failure = ExampleRunner.$elementStack.withValue(reportingPath) { outcomeOf(scopeError, reporter) }

      if case .failed(let error?) = failure { throw error }
      return failure
    }
    return outcome.wrappedValue
  }

  private var isCleanupHook: Bool {
    switch kind {
      case .hook(.afterEach), .hook(.afterEachPeer), .hook(.afterAll): true
      default: false
    }
  }

  private func callScope(_ scope: any ScopeTrait, _ context: TraitContext,
                         _ body: @Sendable () async throws -> Void) async throws {
    switch (isolation, scope) {
      case (.mainActor, let scope as any AsyncMainScopeTrait):
        try await scope.provideScope(for: context, performingOnMainActor: { try await body() })
      case (.nonisolated, let scope as any AsyncScopeTrait):
        try await scope.provideScope(for: context, performing: body)
      default:
        throw IncompatibleScopeError(path: context.path, reason: "An asynchronous scope is required.")
    }
  }

  private func callScope(_ scope: any ScopeTrait, _ context: TraitContext,
                         _ body: @Sendable () throws -> Void) throws {
    switch (isolation, scope) {
      case (.mainActor, let scope as any SyncMainScopeTrait):
        try MainActor.assumeIsolated {
          try scope.provideScope(for: context, performingOnMainActor: { try body() })
        }
      case (.nonisolated, let scope as any SyncScopeTrait):
        try scope.provideScope(for: context, performing: body)
      default:
        throw IncompatibleScopeError(path: context.path, reason: "A synchronous scope is required.")
    }
  }

  /// Finds the first scope incompatible with this run, returning its node,
  /// enclosing groups, and diagnostic. Inspects selected declarations without
  /// invoking user code; `nil` means no conflict was found.
  func firstIncompatibleScope(asynchronous: Bool, allowsConcurrency: Bool,
                              ancestors: [ExampleNode] = [], enclosingScopes: Bool = false)
    -> (node: ExampleNode, ancestors: [ExampleNode], error: IncompatibleScopeError)? {
    guard isSelected
    else { return nil }

    let scopes = scopeTraits
    let path = (ancestors + [self]).map(\.description)

    // Check scopes even when a selected group has no selected children.
    // An incompatible scope is a declaration error, so interrupting the run
    // is intentional even when the group would execute no user code.
    for scope in scopes {
      let compatible = switch (asynchronous, isolation) {
        case (true, .mainActor): scope is any AsyncMainScopeTrait
        case (true, .nonisolated): scope is any AsyncScopeTrait
        case (false, .mainActor): scope is any SyncMainScopeTrait
        case (false, .nonisolated): scope is any SyncScopeTrait
      }
      if !compatible {
        let mode = asynchronous ? "asynchronous" : "synchronous"
        let flavor = "\(mode) \(isolation == .mainActor ? "main-actor" : "nonisolated")"
        return (self, ancestors, .init(path: path, reason: "The scope does not support \(flavor) execution for this element."))
      }
    }
    guard isGroup, !selectedChildren.isEmpty
    else { return nil }

    let activeScopes = enclosingScopes || !scopes.isEmpty
    if !asynchronous && allowsConcurrency && isConcurrent && activeScopes {
      return (self, ancestors, .init(path: path,
                                    reason: "Synchronous concurrent groups cannot preserve enclosing scope task-local values. Run asynchronously or remove .concurrent."))
    }
    let ancestors = ancestors + [self]

    for kind in HookKind.allCases {
      for hook in selectedHooks(kind) {
        if let conflict = hook.firstIncompatibleScope(asynchronous: asynchronous, allowsConcurrency: allowsConcurrency,
                                                       ancestors: ancestors, enclosingScopes: activeScopes) { return conflict }
      }
    }
    let childScopes = activeScopes || selectedHooks(.aroundEachPeer).contains { !$0.scopeTraits.isEmpty }

    for child in selectedChildren {
      if let conflict = child.firstIncompatibleScope(asynchronous: asynchronous, allowsConcurrency: allowsConcurrency,
                                                     ancestors: ancestors, enclosingScopes: childScopes) { return conflict }
    }
    return nil
  }
}

