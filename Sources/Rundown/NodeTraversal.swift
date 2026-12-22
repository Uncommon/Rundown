import Foundation

// This is the one traversal of a spec. It runs every spec: `ExampleRunner.run()`
// and `ExampleGroup.run()` in all four call types go through it, with
// `PlainReporter`, and `runActivity()` for XCTest goes through it with
// `XCTestReporter`.
//
// Isolation is part of the closure types, so the traversal is written once as
// async and the sync version is generated from it with @DeAsyncRD. Both handle
// non-isolated and main-actor nodes. The parts that differ between the flavors
// are in the helpers at the bottom.

/// The per-example hooks accumulated along one branch of the tree.
/// Each concurrent branch receives its own value; closures keep their declared
/// isolation and reporting still happens in the executing example's group.
private struct InheritedHooks: Sendable {
  var before: [ExampleNode] = []
  var after: [ExampleNode] = []
  var around: [ExampleNode] = []

  func including(_ group: ExampleNode) -> Self {
    Self(before: before + group.selectedHooks(.beforeEach),
         after: group.selectedHooks(.afterEach) + after,
         around: around + group.selectedHooks(.aroundEach))
  }
}

// MARK: Traversal

extension ExampleNode {
  /// Runs a group as the root of a run, in its own scope, with a runner of its
  /// own and a fresh path. Errors that the reporter propagates are thrown after
  /// everything has run.
  /// `conditionsResolved` lets generated discovery cases reuse the selection
  /// prepared by their enclosing function without evaluating conditions again.
  @DeAsyncRD
  package func run(with reporter: any Reporter, warnsAboutExcludedFocus: Bool = true,
                   conditionsResolved: Bool = false) async throws {
    if warnsAboutExcludedFocus { warnAboutExcludedFocus() }
    guard isSelected
    else { return }
    await checkIsolation()
    try await runInRootScope(reporter) {
      // Check execution compatibility before predicates, so false conditions
      // cannot hide unsupported conditions, scopes, or around hooks.
      guard try await validateComposition(reporter)
      else { return }
      if conditionsResolved {
        try await runSelected(with: reporter)
      }
      else {
        try await withRunSelection(reporter) { selected in try await selected.runSelected(with: reporter) }
      }
    }
  }

  /// Runs the already selected tree inside its root's trait scopes.
  @DeAsyncRD
  private func runSelected(with reporter: any Reporter) async throws {
    guard !reporter.shouldStop
    else { return }
    if case .failed(let error?) = try await withTraitScopes(reporter, { try await traverse(reporter) }) {
      throw error
    }
  }

  /// Resolves example/group conditions before entering the selected lifecycle.
  /// Reports predicate failures immediately, then propagates the first unhandled
  /// error after independent selected branches and their cleanup finish.
  @DeAsyncRD
  private func withRunSelection(_ reporter: any Reporter,
                                _ body: (Self) async throws -> Void) async throws {
    guard !reporter.shouldStop,
          try handleConditionResult(await evaluateConditions(), reporter)
    else { return }
    guard !reporter.shouldStop
    else { return }
    let selection = await resolvingChildConditions(reporter)
    var firstError = selection.error

    if selection.node.isSelected && !reporter.shouldStop {
      do { try await body(selection.node) }
      catch { firstError = firstError ?? error }
    }
    if let firstError { throw firstError }
  }

  package func warnAboutExcludedFocus() {
    for path in excludedFocusPaths() {
      ExampleRunner.logger.warning("Focused element \"\(path.joined(separator: ", "), privacy: .public)\" is excluded; its focus has no effect")
    }
  }

  @DeAsyncRD
  fileprivate func runInRootScope(_ reporter: any Reporter, _ body: () async throws -> Void) async throws {
    if let current = ExampleRunner.current {
      ExampleRunner.logger.error("running new element \"\(name)\" when already running \"\(current.description)\"")
    }

    var thrown: (any Error)?
    await ExampleRunner.$current.withValue(ExampleRunner()) {
      await ExampleRunner.$elementStack.withValue([]) {
        await withPath {
          await reporter.scope(for: self) {
            do { try await body() }
            catch { thrown = error }
          }
        }
      }
    }
    if let thrown { throw thrown }
  }

  /// Runs `body` with this node on the path, so that code inside it can find
  /// out where it is through `ExampleRunner.current`.
  @DeAsyncRD
  func withPath(_ body: () async -> Void) async {
    await ExampleRunner.$elementStack.withValue(ExampleRunner.elementStack + [self]) {
      await body()
    }
  }

  /// The completion, skip, or failure of an element's execution.
  enum Outcome {
    /// Finished without issues, including an omitted disabled hook
    case completed
    /// A skip, in a place where a skip is not a failure
    case skipped
    /// An error stopped it. This holds the error to rethrow, or `nil` if the
    /// reporter recorded it.
    case failed((any Error)?)
  }

  /// The body of a group: its hooks and children, but not its scope.
  @DeAsyncRD
  fileprivate func traverse(_ reporter: any Reporter, inheriting inherited: InheritedHooks = .init()) async throws {
    guard !reporter.shouldStop
    else { return }
    let selected = selectedChildren
    guard !selected.isEmpty
    else { return }

    let concurrent = isConcurrent && reporter.allowsConcurrency
    let hooks = inherited.including(self)
    try await withGroupHooks(reporter) {
      let error = await forEachChild(selected, concurrently: concurrent) { child in
        guard !reporter.shouldStop
        else { return }
        let outcome = try await child.withTraitScopes(reporter, path: ExampleRunner.elementStack + [child]) {
          try await self.runAround(self.selectedHooks(.aroundEachPeer)[...], reporter) {
            try await self.runElement(child, reporter, inheriting: hooks)
          }
        }
        if case .failed(let error?) = outcome { throw error }
      }
      if let error { throw error }
    }
  }

  /// Returns whether this node's conditions permit it to remain selected.
  /// Evaluates predicates before the parent's peer hooks and wrappers.
  /// Returns false if the run is stopping or a condition disables or fails;
  /// throws failures the reporter propagates. Only a failed condition opens
  /// a reporting scope for this node.
  @DeAsyncRD
  func checkConditionsForSelection(_ reporter: any Reporter) async throws -> Bool {
    guard !reporter.shouldStop
    else { return false }
    guard !conditions.isEmpty
    else { return true }

    var enabled = false
    var propagated: (any Error)?
    await withPath {
      let result = await evaluateConditions()
      let report: () async -> Void = {
        do { enabled = try handleConditionResult(result, reporter) }
        catch { propagated = error }
      }

      if case .failed = result {
        await reporter.scope(for: self, report)
      }
      else {
        await report()
      }
    }
    if let propagated { throw propagated }
    return enabled
  }

  /// Reports a condition result and returns whether this element is enabled.
  /// Disabling is logged without skipping the host test. Failures are recorded
  /// or thrown according to the reporter's policy.
  fileprivate func handleConditionResult(_ result: ConditionResult, _ reporter: any Reporter) throws -> Bool {
    switch result {
      case .enabled:
        return true
      case .disabled(let metadata):
        reporter.reportDisabled(metadata, at: self)
        return false
      case .failed(let error, let sourceLocation):
        if case .failed(let propagated?) = outcomeOfConditionError(error, sourceLocation, reporter) { throw propagated }
        return false
    }
  }

  private func outcomeOfConditionError(_ error: any Error, _ sourceLocation: DeclarationLocation?,
                                       _ reporter: any Reporter) -> Outcome {
    switch reporter.classifyConditionError(error) {
      case .alreadyReported:
        return .failed(nil)
      case .skip:
        _ = reporter.report(error, kind: .skip, at: self, sourceLocation: sourceLocation ?? declarationLocation)
        return .failed(nil)
      case .failure:
        let decision = reporter.report(error, kind: .failure, at: self,
                                       sourceLocation: sourceLocation ?? declarationLocation)

        return .failed(decision == .propagate ? error : nil)
    }
  }

  @DeAsyncRD
  fileprivate func withGroupHooks(_ reporter: any Reporter, _ body: () async throws -> Void) async throws {
    var firstError: (any Error)?
    var setUpSucceeded = true

    for hook in selectedHooks(.beforeAll) {
      guard !reporter.shouldStop
      else { break }
      switch await hook.runLeaf(reporter) {
        case .completed:
          continue
        case .skipped:
          // A local skip abandons the group. Cancellation still unwinds it.
          if !reporter.shouldStop { return }
        case .failed(let error):
          firstError = error
      }
      setUpSucceeded = false
      break
    }
    if setUpSucceeded && !reporter.shouldStop {
      do { try await body() }
      catch { firstError = error }
    }
    // Teardown runs even if setup failed
    for hook in selectedHooks(.afterAll) {
      if case .failed(let error) = await hook.runLeaf(reporter) {
        firstError = firstError ?? error
      }
    }
    if let firstError {
      throw firstError
    }
  }

  @DeAsyncRD
  fileprivate func runElement(_ child: ExampleNode, _ reporter: any Reporter,
                              inheriting hooks: InheritedHooks) async throws {
    guard !reporter.shouldStop
    else { return }
    var firstError: (any Error)?
    var setUpSuccessful = true

    for hook in selectedHooks(.beforeEachPeer) {
      guard !reporter.shouldStop
      else { break }
      switch await hook.runLeaf(reporter) {
        case .completed:
          continue
        case .skipped:
          if !reporter.shouldStop { return }
        case .failed(let error):
          // The element doesn't run, but afterEachPeer still does
          firstError = error
      }
      setUpSuccessful = false
      break
    }
    if setUpSuccessful && !reporter.shouldStop {
      let outcome = await child.runChild(reporter, inheriting: hooks)
      // An example that skips is swallowed, and afterEachPeer still runs
      if case .failed(let error) = outcome {
        firstError = error
      }
    }
    for hook in selectedHooks(.afterEachPeer) {
      if case .failed(let error) = await hook.runLeaf(reporter) {
        firstError = firstError ?? error
      }
    }
    if let firstError {
      throw firstError
    }
  }

  /// A nested group or an example, in its own scope
  @DeAsyncRD
  fileprivate func runChild(_ reporter: any Reporter, inheriting hooks: InheritedHooks) async -> Outcome {
    guard isGroup
    else {
      do {
        try await runAround(hooks.around[...], reporter) {
          try await self.runExampleWithHooks(hooks, reporter)
        }
        return .completed
      }
      catch { return .failed(error) }
    }

    var outcome = Outcome.completed

    await withPath {
      await reporter.scope(for: self) {
        // Errors from inside a group have already been reported
        do { try await traverse(reporter, inheriting: hooks) }
        catch { outcome = .failed(error) }
      }
    }
    return outcome
  }

  /// Runs this example with its inherited setup and cleanup hooks, after all
  /// enclosing group setup has finished. Cleanup unwinds even when setup fails
  /// or skips.
  @DeAsyncRD
  fileprivate func runExampleWithHooks(_ hooks: InheritedHooks, _ reporter: any Reporter) async throws {
    var firstError: (any Error)?
    var setUpSucceeded = true
    for hook in hooks.before {
      guard !reporter.shouldStop
      else {
        setUpSucceeded = false
        break
      }
      switch await hook.runLeaf(reporter) {
        case .completed:
          continue
        case .skipped:
          break
        case .failed(let error):
          firstError = error
      }
      setUpSucceeded = false
      break
    }
    if setUpSucceeded && !reporter.shouldStop {
      if case .failed(let error) = await runLeaf(reporter) {
        firstError = error
      }
    }
    for hook in hooks.after {
      if case .failed(let error) = await hook.runLeaf(reporter) {
        firstError = firstError ?? error
      }
    }
    if let firstError { throw firstError }
  }

  /// An example or hook: calls its body in its scope, and reports an error.
  @DeAsyncRD
  fileprivate func runLeaf(_ reporter: any Reporter) async -> Outcome {
    let outcome = Box(Outcome.completed)

    await withPath {
      await reporter.scope(for: self) {
        if case .hook(let phase) = kind {
          switch await evaluateConditions() {
            case .enabled: break
            case .disabled(let metadata):
              reporter.reportDisabled(metadata, at: self)
              // A skipped outcome would abandon setup rather than omit one hook.
              return
            case .failed(let error, let sourceLocation):
              outcome.wrappedValue = outcomeOfConditionError(error, sourceLocation, reporter)
              return
          }
          switch phase {
            case .beforeAll, .beforeEach, .beforeEachPeer:
              // A suspended condition may return after the host is cancelled.
              guard !reporter.shouldStop
              else { return }
            default: break
          }
        }
        let execute: @Sendable () async throws -> Void = {
          do {
            try await FixtureExecution.$shouldStop.withValue({ reporter.shouldStop }) {
              try await callBody()
            }
          }
          catch {
            outcome.wrappedValue = outcomeOf(error, reporter)
            if case .failed(let error?) = outcome.wrappedValue { throw error }
          }
        }
        do {
          if case .hook = kind {
            switch try await withTraitScopes(reporter, execute) {
              case .completed: break
              case .skipped: outcome.wrappedValue = .skipped
              case .failed(let error): outcome.wrappedValue = .failed(error)
            }
          }
          else { try await execute() }
        }
        catch { outcome.wrappedValue = .failed(error) }
      }
    }
    return outcome.wrappedValue
  }

  func outcomeOf(_ error: any Error, _ reporter: any Reporter) -> Outcome {
    if let errors = error as? FixtureErrors {
      return outcomeOfFixtureErrors(errors, reporter)
    }
    switch reporter.classify(error) {
      case .alreadyReported:
        return .failed(nil)
      case .skip:
        _ = reporter.report(error, kind: .skip, at: self)
        // The caller checks whether the reporter has asked to stop the run.
        return .skipped
      case .failure:
        let decision = reporter.report(error, kind: .failure, at: self)

        return .failed(decision == .propagate ? error : nil)
    }
  }

  private func outcomeOfFixtureErrors(_ errors: FixtureErrors, _ reporter: any Reporter) -> Outcome {
    var failed = false
    var skipped = false
    var firstError: (any Error)?
    for failure in errors.failures {
      let outcome: Outcome
      if let phase = failure.phase {
        // This reporting node isn't part of the tree and has no executable
        // body. The example remains the unit of selection and scheduling.
        let phaseNode = ExampleNode(kind: .example, name: phase.description,
                                    declarationLocation: declarationLocation,
                                    traits: [], isolation: isolation, execution: execution,
                                    body: nil, around: nil, children: [], hooks: [:])
        outcome = ExampleRunner.$elementStack.withValue(ExampleRunner.elementStack + [phase]) {
          phaseNode.outcomeOf(failure.error, reporter)
        }
      }
      else {
        outcome = outcomeOf(failure.error, reporter)
      }
      switch outcome {
        case .completed: break
        case .skipped: skipped = true
        case .failed(let error):
          failed = true
          firstError = firstError ?? error
      }
    }
    if failed { return .failed(firstError) }
    return skipped ? .skipped : .completed
  }

  /// Nests around hooks, outermost first, around `inner`.
  ///
  /// An around hook has no reporting scope, but an error it throws is reported. One
  /// that comes out of `inner` has been reported already, so it is only
  /// passed along. See `innerThrew` below for how the two are told apart.
  @DeAsyncRD
  fileprivate func runAround(_ hooks: ArraySlice<ExampleNode>,
                             _ reporter: any Reporter,
                             inner: @Sendable () async throws -> Void) async throws {
    guard !reporter.shouldStop
    else { return }
    guard let hook = hooks.first
    else { return try await inner() }

    if !hook.conditions.isEmpty {
      var result = ConditionResult.enabled
      await hook.withPath { result = await hook.evaluateConditions() }
      switch result {
        case .enabled: break
        case .disabled(let metadata):
          reporter.reportDisabled(metadata, at: hook)
          return try await runAround(hooks.dropFirst(), reporter, inner: inner)
        case .failed(let error, let sourceLocation):
          if case .failed(let propagated?) = hook.outcomeOfConditionError(error, sourceLocation, reporter) { throw propagated }
          return
      }
    }
    guard !reporter.shouldStop
    else { return }

    // The hook gets a callback that runs everything inside it. If that
    // callback throws, the error goes up through the hook's own code, which
    // can let it pass or throw something else. When an error comes out of
    // `callAround`, there's nothing in it to say whether the hook made it or
    // the callback did. So the callback notes that it threw, in `innerThrew`,
    // which is a `Box` because the callback is `@Sendable`.
    let outcome = try await hook.withTraitScopes(reporter, path: ExampleRunner.elementStack + [hook]) {
      let innerThrew = Box(false)
      do {
        try await hook.callAround {
          do { try await self.runAround(hooks.dropFirst(), reporter, inner: inner) }
          catch {
            innerThrew.set()
            throw error
          }
        }
      }
      catch {
        // If the callback threw, the error is assumed to be the one that came
        // out of it. It was reported where it happened, so reporting it again
        // here would count it twice. A hook that catches the callback's error
        // and throws a different one is treated the same, and that error isn't
        // reported.
        guard !innerThrew.wrappedValue
        else { throw error }

        // Otherwise the hook threw it, before calling the callback or after it
        // returned.
        // A skip ends only the hook. Before the callback, that means the element
        // doesn't run and nothing needs undoing. After it, the element and its
        // teardown have already run.
        if case .failed(let error?) = hook.outcomeOf(error, reporter) {
          throw error
        }
      }
    }
    if case .failed(let error?) = outcome { throw error }
  }
}

#if canImport(Darwin) && compiler(>=6.4)
extension ExampleNode {
  /// Runs `cases` inside the scopes and setup/cleanup of the root group.
  /// Resolves example/group conditions first, then calls `cases` with the selected
  /// tree only if examples remain and setup succeeds. Generated cases reuse that
  /// selection and omit root conditions, trait scopes, and group setup/cleanup,
  /// which this function owns.
  package func withDiscoveryRootLifecycle(with reporter: any Reporter,
                                          _ cases: @Sendable (ExampleNode) async throws -> Void) async throws {
    guard !selectedChildren.isEmpty, !reporter.shouldStop
    else { return }
    try await runInRootScope(reporter) {
      guard try await validateComposition(reporter)
      else { return }
      try await withRunSelection(reporter) { selected in
        let outcome = try await selected.withTraitScopes(reporter) {
          try await selected.withGroupHooks(reporter) {
            // Each generated case enters its own traversal and path.
            try await ExampleRunner.$current.withValue(nil) {
              try await ExampleRunner.$elementStack.withValue([]) { try await cases(selected) }
            }
          }
        }
        if case .failed(let error?) = outcome {
          throw error
        }
      }
    }
  }
}
#endif

// MARK: Per-flavor helpers

/// Keeps the first error from a set of concurrent children.
private final class FirstError: @unchecked Sendable {
  private let lock = NSLock()
  private var error: (any Error)?

  func note(_ newError: any Error) {
    lock.withLock { error = error ?? newError }
  }

  var value: (any Error)? { lock.withLock { error } }
}

extension ExampleNode {
  /// Async: any body can be called. A main-actor body is awaited, which hops
  /// to the main actor and back.
  fileprivate func callBody() async throws {
    switch body {
      case .sync(let body): try body()
      case .async(let body): try await body()
      case .syncMain(let body): try await body()
      case .asyncMain(let body): try await body()
      case nil: preconditionFailure("node has no body")
    }
  }

  /// Sync: an async body can't be called. A main-actor body is called with
  /// `assumeIsolated`, which relies on the entry point for a main-actor group
  /// being `@MainActor`.
  fileprivate func callBody() throws {
    switch body {
      case .sync(let body): try body()
      case .syncMain(let body): try MainActor.assumeIsolated { try body() }
      case .async, .asyncMain: throw UnexpectedAsyncError()
      case nil: preconditionFailure("node has no body")
    }
  }

  fileprivate func callAround(_ inner: @Sendable () async throws -> Void) async throws {
    switch around {
      case .async(let around): try await around { try await inner() }
      case .asyncMain(let around): try await around { try await inner() }
      case .sync, .syncMain:
        throw SynchronousAroundHookError(path: (ExampleRunner.current?.path ?? []) + [description])
      case nil: preconditionFailure("node has no around body")
    }
  }

  fileprivate func callAround(_ inner: @Sendable () throws -> Void) throws {
    switch around {
      case .sync(let around): try around { try inner() }
      case .syncMain(let around): try MainActor.assumeIsolated { try around { try inner() } }
      case .async, .asyncMain: throw UnexpectedAsyncError()
      case nil: preconditionFailure("node has no around body")
    }
  }
}

extension ExampleNode {
  /// Checks concurrency, scopes, and around hooks before asynchronous execution.
  /// Main-actor concurrency throws `ConcurrentDisallowedError`.
  /// Returns false if stopping or a conflict is recorded; throws if the
  /// reporter requests propagation of another conflict.
  fileprivate func validateComposition(_ reporter: any Reporter) async throws -> Bool {
    guard !reporter.shouldStop
    else { return false }
    try validateConcurrency(allowsConcurrency: reporter.allowsConcurrency)
    guard try validateScopes(reporter, asynchronous: true)
    else { return false }
    guard let conflict = firstSynchronousAroundHook()
    else { return true }

    let error = conflict.error
    let decision = ExampleRunner.$elementStack.withValue(conflict.groups) {
      reporter.report(error, kind: .failure, at: conflict.hook)
    }
    if decision == .propagate { throw error }
    return false
  }

  /// Checks concurrency, scopes, and conditions before synchronous execution,
  /// including cleanup hooks, without evaluating predicates.
  /// Main-actor concurrency throws `ConcurrentDisallowedError`. Other conflicts
  /// return false if recorded or throw if the reporter requests propagation.
  fileprivate func validateComposition(_ reporter: any Reporter) throws -> Bool {
    guard !reporter.shouldStop
    else { return false }
    try validateConcurrency(allowsConcurrency: reporter.allowsConcurrency)
    guard try validateScopes(reporter, asynchronous: false)
    else { return false }
    guard let conflict = firstAsyncOnlyCondition()
    else { return true }

    let target = conflict.node
    let error = AsynchronousConditionError(path: (conflict.ancestors + [target]).map(\.description))
    let path = conflict.ancestors + (target.isAroundHook ? [] : [target])
    let decision = ExampleRunner.$elementStack.withValue(path) {
      reporter.report(error, kind: .failure, at: target,
                      sourceLocation: conflict.sourceLocation ?? target.declarationLocation)
    }

    if decision == .propagate { throw error }
    return false
  }

  /// Rejects main-actor concurrent groups in the structurally selected subtree.
  /// Reporters that serialize children leave `.concurrent` inactive.
  private func validateConcurrency(allowsConcurrency: Bool) throws {
    guard allowsConcurrency, isSelected, isGroup, !selectedChildren.isEmpty
    else { return }
    if isConcurrent && isolation == .mainActor { throw ConcurrentDisallowedError() }
    for child in selectedChildren {
      try child.validateConcurrency(allowsConcurrency: allowsConcurrency)
    }
  }

  private func validateScopes(_ reporter: any Reporter, asynchronous: Bool) throws -> Bool {
    guard let conflict = firstIncompatibleScope(asynchronous: asynchronous, allowsConcurrency: reporter.allowsConcurrency)
    else { return true }

    let path = conflict.ancestors + (conflict.node.isAroundHook ? [] : [conflict.node])
    let decision = ExampleRunner.$elementStack.withValue(path) {
      reporter.report(conflict.error, kind: .failure, at: conflict.node)
    }

    if decision == .propagate { throw conflict.error }
    return false
  }

  /// Accepts any caller isolation for asynchronous execution, because
  /// main-actor bodies are awaited.
  fileprivate func checkIsolation() async {}

  /// Traps before synchronous setup if this group requires the main actor and
  /// the caller is not isolated to it. Its bodies later use `assumeIsolated`.
  fileprivate func checkIsolation() {
    // A sync group can't mix isolations, so the root says what is inside
    if isolation == .mainActor {
      MainActor.preconditionIsolated("a group with main-actor nodes has to be run on the main actor")
    }
  }

  /// Runs `body` for each child, one after another or all at once, and returns
  /// the first error. An error doesn't stop the other children.
  ///
  /// Async: children run in a task group, and inherit the runner and the path.
  fileprivate func forEachChild(_ children: [ExampleNode],
                                concurrently: Bool,
                                _ body: @escaping @Sendable (ExampleNode) async throws -> Void) async -> (any Error)? {
    let first = FirstError()

    if concurrently {
      await withTaskGroup(of: Void.self) { group in
        for child in children {
          group.addTask {
            do { try await body(child) }
            catch { first.note(error) }
          }
        }
      }
    }
    else {
      for child in children {
        do { try await body(child) }
        catch { first.note(error) }
      }
    }
    return first.value
  }

  /// Sync: children run with `DispatchQueue.concurrentPerform()`. Its threads
  /// don't inherit task-locals, so the runner and the path are bound again.
  fileprivate func forEachChild(_ children: [ExampleNode],
                                concurrently: Bool,
                                _ body: @escaping @Sendable (ExampleNode) throws -> Void) -> (any Error)? {
    let first = FirstError()

    if concurrently {
      let runner = ExampleRunner.current
      let path = ExampleRunner.elementStack

      DispatchQueue.concurrentPerform(iterations: children.count) { index in
        ExampleRunner.$current.withValue(runner) {
          ExampleRunner.$elementStack.withValue(path) {
            do { try body(children[index]) }
            catch { first.note(error) }
          }
        }
      }
    }
    else {
      for child in children {
        do { try body(child) }
        catch { first.note(error) }
      }
    }
    return first.value
  }
}
