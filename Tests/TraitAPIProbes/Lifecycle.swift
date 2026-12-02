// A sequential reference model for T0's agreed lifecycle, not a replacement
// for NodeTraversal. Production selection, reporting and discovery need their
// own integration tests when traits are implemented.
import Foundation

private final class Trace: @unchecked Sendable {
  // All access to mutable probe state is protected by this lock.
  private let lock = NSLock()
  private var storage: [String] = []

  func note(_ event: String) {
    lock.withLock { storage.append(event) }
  }

  var events: [String] { lock.withLock { storage } }
  func count(_ event: String) -> Int { events.filter { $0 == event }.count }
}

private enum ModelError: Error { case expected, incompatible }

private struct Gate: SyncConditionTrait {
  let name: String
  let trace: Trace
  var enabled = true
  var fails = false

  func evaluateSynchronously() throws -> Bool {
    trace.note("gate:\(name)")
    if fails { throw ModelError.expected }
    return enabled
  }
}

private struct Wrapper: AsyncScopeTrait {
  let name: String
  let trace: Trace
  var failsOnEntry = false
  var failsOnExit = false

  func provideScope(for context: TraitContext, performing body: AsyncBody) async throws {
    trace.note("scope+:\(name)")
    if failsOnEntry { throw ModelError.expected }
    do { try await body() }
    catch {
      trace.note("scope-:\(name)")
      throw error
    }
    trace.note("scope-:\(name)")
    if failsOnExit { throw ModelError.expected }
  }
}

private struct Hook: Sendable {
  let name: String
  let phase: TraitElement.HookKind
  var traits: [any Trait] = []
  var action: AsyncBody = {}
  var selected = true
}

private struct Node: Sendable {
  let name: String
  var group = false
  var traits: [any Trait] = []
  var hooks: [Hook] = []
  var children: [Node] = []
  var body: AsyncBody = {}
  var fixture = false
  var focused = false
  var excluded = false
  var selected = true

  var contributesFocus: Bool {
    !excluded && (focused || children.contains { $0.contributesFocus })
  }

  func selecting(_ parentSelected: Bool = true) -> Self {
    var node = self
    node.selected = parentSelected && !excluded
    let hasFocus = children.contains { $0.contributesFocus }
    node.children = children.map { $0.selecting(node.selected && (!hasFocus || $0.contributesFocus)) }
    return node
  }
}

private struct EachHooks: Sendable {
  var before: [Hook] = []
  var after: [Hook] = []
  var around: [Hook] = []

  func including(_ hooks: [Hook]) -> Self {
    .init(before: before + hooks.filter { $0.phase == .beforeEach },
          after: hooks.filter { $0.phase == .afterEach } + after,
          around: around + hooks.filter { $0.phase == .aroundEach })
  }
}

private struct Model: Sendable {
  let trace: Trace
  let mode: TraitContext.Execution
  private let runID = UUID()

  func run(_ declaration: Node) async throws {
    let root = declaration.selecting()
    try validate(root)
    await enter(root, path: [], peers: [], inherited: .init())
  }

  // Inspect all structurally selected capabilities before any user gate/setup.
  // A dynamic false group gate cannot hide an incompatible cleanup capability.
  private func validate(_ node: Node) throws {
    guard node.selected else { return }
    for trait in node.traits + node.hooks.filter(\.selected).flatMap(\.traits) {
      if mode == .sync && trait is any AsyncConditionTrait && !(trait is any SyncConditionTrait) {
        throw ModelError.incompatible
      }
      if trait is any ScopeTrait {
        if mode == .sync && !(trait is any SyncScopeTrait) { throw ModelError.incompatible }
        if mode == .async && !(trait is any AsyncScopeTrait) { throw ModelError.incompatible }
      }
    }
    for child in node.children { try validate(child) }
  }

  private func enabled(_ traits: [any Trait]) async throws -> Bool {
    for trait in traits {
      if mode == .sync, let condition = trait as? any SyncConditionTrait {
        if try !condition.evaluateSynchronously() { return false }
      }
      else if let condition = trait as? any AsyncConditionTrait {
        if try await !condition.evaluate() { return false }
      }
    }
    return true
  }

  private func enter(_ node: Node, path: [Int], peers: [Hook], inherited: EachHooks) async {
    guard node.selected, !node.group || node.children.contains(where: \.selected)
    else { return }
    do {
      guard try await enabled(node.traits)
      else {
        trace.note("disabled:\(node.name)")
        return
      }
      try await scopes(node, path: path, from: 0) {
        try await around(peers.filter { $0.phase == .aroundEachPeer }) {
          try await lifecycle(before: peers.filter { $0.phase == .beforeEachPeer },
                              after: peers.filter { $0.phase == .afterEachPeer }) {
            if node.group {
              let each = inherited.including(node.hooks)
              try await lifecycle(before: node.hooks.filter { $0.phase == .beforeAll },
                                  after: node.hooks.filter { $0.phase == .afterAll }) {
                for (index, child) in node.children.enumerated() {
                  await enter(child, path: path + [index], peers: node.hooks, inherited: each)
                }
              }
            }
            else {
              try await around(inherited.around) {
                try await lifecycle(before: inherited.before, after: inherited.after) {
                  if node.fixture { trace.note("fixture+:\(node.name)") }
                  do {
                    trace.note("body:\(node.name)")
                    try await node.body()
                  }
                  catch {
                    if node.fixture { trace.note("fixture-:\(node.name)") }
                    throw error
                  }
                  if node.fixture { trace.note("fixture-:\(node.name)") }
                }
              }
            }
          }
        }
      }
    }
    catch { trace.note("failure:\(node.name)") }
  }

  private func scopes(_ node: Node, path: [Int], from index: Int, body: AsyncBody) async throws {
    guard index < node.traits.count
    else { return try await body() }
    precondition(mode == .async || !(node.traits[index] is any ScopeTrait),
                 "This async reference driver only models sync condition/preflight paths; typed sync scopes are probed separately")
    guard let scope = node.traits[index] as? any AsyncScopeTrait
    else { return try await scopes(node, path: path, from: index + 1, body: body) }
    let element = TraitElement(id: .init(runID: runID, position: path.map { .child($0) }),
                               kind: node.group ? .group : .example, name: node.name,
                               path: [node.name], declarationLocation: nil)
    let attachments = node.traits.enumerated().map {
      TraitAttachment(id: .init(elementID: element.id, ordinal: $0.offset), trait: $0.element,
                      origin: element, ordinal: $0.offset)
    }
    let context = TraitContext(element: element, lifecycleElement: element, path: element.path,
                               execution: mode, isolation: .nonisolated, attachment: attachments[index],
                               declaredTraits: attachments, effectiveTraits: attachments)
    guard scope.providesScope(for: context)
    else { return try await scopes(node, path: path, from: index + 1, body: body) }
    try await scope.provideScope(for: context) {
      try await scopes(node, path: path, from: index + 1, body: body)
    }
  }

  private func hook(_ hook: Hook) async throws {
    guard hook.selected else { return }
    guard try await enabled(hook.traits)
    else {
      trace.note("omitted:\(hook.name)")
      return
    }
    trace.note("hook:\(hook.name)")
    try await hook.action()
  }

  private func lifecycle(before: [Hook], after: [Hook], body: AsyncBody) async throws {
    var failure: (any Error)?
    do {
      for setup in before { try await hook(setup) }
      try await body()
    }
    catch { failure = error }
    for cleanup in after {
      do { try await hook(cleanup) }
      catch { if failure == nil { failure = error } }
    }
    if let failure { throw failure }
  }

  private func around(_ hooks: [Hook], from index: Int = 0, body: AsyncBody) async throws {
    guard index < hooks.count else { return try await body() }
    let hook = hooks[index]
    guard hook.selected else { return try await around(hooks, from: index + 1, body: body) }
    guard try await enabled(hook.traits)
    else {
      trace.note("omitted:\(hook.name)")
      return try await around(hooks, from: index + 1, body: body)
    }
    trace.note("around+:\(hook.name)")
    do { try await around(hooks, from: index + 1, body: body) }
    catch {
      trace.note("around-:\(hook.name)")
      throw error
    }
    trace.note("around-:\(hook.name)")
  }
}

public func checkLifecycleProbes(importedCondition: any Trait) async throws {
  let trace = Trace()
  let root = Node(name: "root", group: true,
                  traits: [Gate(name: "root", trace: trace), Wrapper(name: "root", trace: trace)],
                  hooks: [Hook(name: "root.setup", phase: .beforeAll),
                          Hook(name: "root.each", phase: .aroundEach),
                          Hook(name: "root.before", phase: .beforeEach),
                          Hook(name: "root.after", phase: .afterEach),
                          Hook(name: "root.peer", phase: .aroundEachPeer),
                          Hook(name: "root.peer.before", phase: .beforeEachPeer),
                          Hook(name: "root.peer.after", phase: .afterEachPeer),
                          Hook(name: "root.cleanup", phase: .afterAll)],
                  children: [Node(name: "inner", group: true,
                                  traits: [Gate(name: "inner", trace: trace), Wrapper(name: "inner", trace: trace)],
                                  hooks: [Hook(name: "inner.setup", phase: .beforeAll),
                                          Hook(name: "inner.cleanup", phase: .afterAll)],
                                  children: [Node(name: "leaf",
                                                  traits: [Gate(name: "leaf", trace: trace), Wrapper(name: "leaf", trace: trace)],
                                                  fixture: true)])])
  let expected = ["gate:root", "scope+:root", "hook:root.setup", "gate:inner", "scope+:inner",
                  "around+:root.peer", "hook:root.peer.before", "hook:inner.setup", "gate:leaf",
                  "scope+:leaf", "around+:root.each", "hook:root.before", "fixture+:leaf", "body:leaf",
                  "fixture-:leaf", "hook:root.after", "around-:root.each", "scope-:leaf",
                  "hook:inner.cleanup", "hook:root.peer.after", "around-:root.peer", "scope-:inner",
                  "hook:root.cleanup", "scope-:root"]
  try await Model(trace: trace, mode: .async).run(root)
  precondition(trace.events == expected, "Unexpected full-lifecycle trace: \(trace.events)")
  try await Model(trace: trace, mode: .async).run(root)
  precondition(trace.events == expected + expected, "Gate state escaped its run")
  print("PASS: nested gate/scope/peer/fixture lifecycle trace and repeated runs")
  print("TRACE: " + expected.joined(separator: " -> "))

  let reused = Trace()
  let sharedGate = Gate(name: "shared", trace: reused)
  let sharedTree = Node(name: "root", group: true,
                         children: [Node(name: "one", group: true, traits: [sharedGate], children: [Node(name: "one.leaf")]),
                                    Node(name: "two", group: true, traits: [sharedGate], children: [Node(name: "two.leaf")])])
  try await Model(trace: reused, mode: .async).run(sharedTree)
  precondition(reused.count("gate:shared") == 2)

  let disabled = Trace()
  let disabledTree = Node(name: "root", group: true,
                          hooks: [Hook(name: "ancestor.setup", phase: .beforeAll),
                                  Hook(name: "peer.setup", phase: .beforeEachPeer),
                                  Hook(name: "ancestor.cleanup", phase: .afterAll)],
                          children: [Node(name: "off", group: true,
                                          traits: [Gate(name: "off", trace: disabled, enabled: false),
                                                   Gate(name: "never", trace: disabled)],
                                          hooks: [Hook(name: "never", phase: .beforeAll)],
                                          children: [Node(name: "never", traits: [Gate(name: "never", trace: disabled)])]),
                                     Node(name: "off.leaf", traits: [Gate(name: "off.leaf", trace: disabled, enabled: false)], fixture: true),
                                     Node(name: "sibling")])
  try await Model(trace: disabled, mode: .async).run(disabledTree)
  precondition(disabled.count("gate:never") == 0 && disabled.count("hook:never") == 0)
  precondition(disabled.count("hook:peer.setup") == 1 && disabled.count("body:sibling") == 1)
  precondition(disabled.count("fixture+:off.leaf") == 0 && disabled.count("hook:ancestor.cleanup") == 1)

  let focus = Trace()
  let focusedTree = Node(name: "root", group: true,
                         children: [Node(name: "focused.off", traits: [Gate(name: "focused", trace: focus, enabled: false)], focused: true),
                                    Node(name: "unfocused", traits: [Gate(name: "unfocused", trace: focus)]),
                                    Node(name: "excluded", traits: [importedCondition], focused: true, excluded: true)])
  try await Model(trace: focus, mode: .sync).run(focusedTree)
  precondition(focus.count("disabled:focused.off") == 1 && focus.count("gate:unfocused") == 0)
  precondition(!focus.events.contains { $0.hasPrefix("body:") })
  let excludedFocus = Node(name: "root", group: true,
                           children: [Node(name: "excluded", focused: true, excluded: true), Node(name: "ordinary")])
  try await Model(trace: focus, mode: .sync).run(excludedFocus)
  precondition(focus.count("body:ordinary") == 1)
  print("PASS: local disabling, short-circuiting, focus/exclusion, and ancestor cleanup")

  let hooks = Trace()
  let hookTree = Node(name: "root", group: true,
                      hooks: [Hook(name: "off.setup", phase: .beforeEach, traits: [Gate(name: "setup", trace: hooks, enabled: false)]),
                              Hook(name: "remaining.setup", phase: .beforeEach),
                              Hook(name: "independent.cleanup", phase: .afterEach),
                              Hook(name: "off.cleanup", phase: .afterEach, traits: [Gate(name: "cleanup", trace: hooks, enabled: false)]),
                              Hook(name: "remaining.cleanup", phase: .afterEach),
                              Hook(name: "off.peer", phase: .aroundEachPeer, traits: [Gate(name: "peer.off", trace: hooks, enabled: false)]),
                              Hook(name: "off.around", phase: .aroundEach, traits: [Gate(name: "around.off", trace: hooks, enabled: false)]),
                              Hook(name: "on.around", phase: .aroundEach, traits: [Gate(name: "around.on", trace: hooks)])],
                      children: [Node(name: "one"), Node(name: "two")])
  try await Model(trace: hooks, mode: .async).run(hookTree)
  for gate in ["setup", "cleanup", "peer.off", "around.off", "around.on"] { precondition(hooks.count("gate:\(gate)") == 2) }
  for hook in ["off.setup", "off.cleanup"] { precondition(hooks.count("hook:\(hook)") == 0) }
  for hook in ["remaining.setup", "independent.cleanup", "remaining.cleanup"] { precondition(hooks.count("hook:\(hook)") == 2) }
  precondition(hooks.count("around+:off.around") == 0 && hooks.count("body:two") == 1)
  precondition(hooks.count("around+:off.peer") == 0)
  precondition(hooks.count("around+:on.around") == 2 && hooks.count("around-:on.around") == 2)
  print("PASS: independently disabled hooks and once-per-invocation around-wrapper gates")

  let preflight = Trace()
  let incompatible = Node(name: "root", group: true,
                          traits: [Gate(name: "root", trace: preflight, enabled: false)],
                          hooks: [Hook(name: "setup", phase: .beforeAll),
                                  Hook(name: "cleanup", phase: .afterAll, traits: [importedCondition])],
                          children: [Node(name: "leaf")])
  do {
    try await Model(trace: preflight, mode: .sync).run(incompatible)
    preconditionFailure("Async cleanup condition was accepted in sync mode")
  }
  catch ModelError.incompatible {}
  precondition(preflight.events.isEmpty, "Validation ran user gates or setup")
  print("PASS: selected async-only cleanup rejected before gates or setup")

  let failures = Trace()
  let failing = Node(name: "root", group: true,
                      hooks: [Hook(name: "root.cleanup", phase: .afterAll), Hook(name: "example.cleanup", phase: .afterEach)],
                      children: [Node(name: "gate.error", traits: [Gate(name: "error", trace: failures, fails: true)]),
                                 Node(name: "entry.error", traits: [Wrapper(name: "entry", trace: failures, failsOnEntry: true)]),
                                 Node(name: "body.error", traits: [Wrapper(name: "body", trace: failures)],
                                      body: { throw ModelError.expected }, fixture: true),
                                 Node(name: "exit.error", traits: [Wrapper(name: "exit", trace: failures, failsOnExit: true)]),
                                 Node(name: "sibling")])
  try await Model(trace: failures, mode: .async).run(failing)
  for name in ["gate.error", "entry.error", "body.error", "exit.error"] { precondition(failures.count("failure:\(name)") == 1) }
  precondition(failures.count("body:gate.error") == 0 && failures.count("body:entry.error") == 0)
  precondition(failures.count("fixture-:body.error") == 1 && failures.count("scope-:body") == 1)
  precondition(failures.count("hook:example.cleanup") == 3 && failures.count("hook:root.cleanup") == 1)
  precondition(failures.count("body:sibling") == 1)
  print("PASS: gate/scope/body failures, cleanup, and sibling continuation")
}
