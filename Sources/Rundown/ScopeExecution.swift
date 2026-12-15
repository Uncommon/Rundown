extension ExampleNode {
  /// Scope traits attached directly to this node, in declaration order,
  /// including duplicates.
  var scopeTraits: [any Trait] { traits.filter(isScopeTrait) }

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
  private func runTraitScopes(_ scopes: ArraySlice<any Trait>, _ context: TraitContext,
                              _ reporter: any Reporter,
                              _ body: @Sendable () async throws -> Void) async throws -> Outcome {
    guard let scope = scopes.first
    else {
      try await body()
      return .completed
    }

    let innerThrew = Box(false)
    let outcome = Box(Outcome.completed)

    do {
      try await callScope(scope, context) {
        do { outcome.wrappedValue = try await runTraitScopes(scopes.dropFirst(), context, reporter, body) }
        catch {
          innerThrew.set()
          throw error
        }
      }
    }
    catch {
      guard !innerThrew.wrappedValue
      else { throw error }

      // Around-hook reporters append the hook name to the enclosing path.
      let reportingPath = isAroundHook ? Array(ExampleRunner.elementStack.dropLast()) : ExampleRunner.elementStack
      let failure = ExampleRunner.$elementStack.withValue(reportingPath) { outcomeOf(error, reporter) }

      if case .failed(let error?) = failure { throw error }
      return failure
    }
    return outcome.wrappedValue
  }

  private func callScope(_ scope: any Trait, _ context: TraitContext,
                         _ body: @Sendable () async throws -> Void) async throws {
    if isolation == .mainActor, let scope = scope as? any AsyncMainScopeTrait {
      try await scope.provideScope(for: context, performingOnMainActor: { try await body() })
    }
    else if isolation == .nonisolated, let scope = scope as? any AsyncScopeTrait {
      try await scope.provideScope(for: context, performing: body)
    }
    else { throw IncompatibleScopeError(path: context.path, reason: "An asynchronous scope is required.") }
  }

  private func callScope(_ scope: any Trait, _ context: TraitContext,
                         _ body: @Sendable () throws -> Void) throws {
    if isolation == .mainActor, let scope = scope as? any SyncMainScopeTrait {
      try MainActor.assumeIsolated {
        try scope.provideScope(for: context, performingOnMainActor: { try body() })
      }
    }
    else if isolation == .nonisolated, let scope = scope as? any SyncScopeTrait {
      try scope.provideScope(for: context, performing: body)
    }
    else { throw IncompatibleScopeError(path: context.path, reason: "A synchronous scope is required.") }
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

    for scope in scopes {
      let compatible: Bool
      if asynchronous {
        compatible = isolation == .mainActor ? scope is any AsyncMainScopeTrait : scope is any AsyncScopeTrait
      }
      else {
        compatible = isolation == .mainActor ? scope is any SyncMainScopeTrait : scope is any SyncScopeTrait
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

func isScopeTrait(_ trait: any Trait) -> Bool {
  trait is any SyncScopeTrait || trait is any AsyncScopeTrait
    || trait is any SyncMainScopeTrait || trait is any AsyncMainScopeTrait
}
