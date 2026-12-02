import TraitProbeCore
import TraitProbeIntegration
import Testing

private let context = makeProbeContexts(for: SyncScope())[0]

private func acceptsTesting(_ trait: any Testing.TestTrait) {}

private func checkConditions() async throws {
  let imported = Testing.ConditionTrait.enabled(if: true, "existing comment",
                                               sourceLocation: .init(fileID: #fileID, filePath: #filePath,
                                                                     line: #line, column: #column))
  let traits: [any TraitProbeCore.Trait] = [SyncCondition.enabled(if: true),
                                          AsyncCondition.enabled { true }, imported, SharedCondition()]
  for trait in traits {
    guard let condition = trait as? any AsyncConditionTrait
    else { preconditionFailure("Condition capability was lost") }
    let enabled = try await condition.evaluate()
    precondition(enabled)
  }
  precondition(imported.traitMetadata.comments == ["existing comment"])
  precondition((imported as any TraitProbeCore.Trait) is any AsyncConditionTrait)
  precondition(!((imported as any TraitProbeCore.Trait) is any SyncConditionTrait))
  let disabled = try requiringSync(SyncCondition.disabled)
  precondition(!disabled)
  let shared = SharedCondition()
  acceptsTesting(shared)
  acceptsTesting(SharedScope())
  precondition(shared.comments.isEmpty)
  precondition(shared.traitMetadata.comments == ["shared condition"])
}

private struct Unsupported: Testing.TestTrait {}

private func checkErasedConversion() throws {
  let existing: any Testing.Trait = Testing.ConditionTrait.requiresService
  let unevaluated = Testing.ConditionTrait.enabled(if: { () -> Bool in
    preconditionFailure("Conversion evaluated a condition")
  }(), sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  let converted = try checkedTraits([existing, SharedCondition(), existing, unevaluated])
  precondition(converted.count == 4)
  precondition(converted[0] is Testing.ConditionTrait && converted[1] is SharedCondition)
  precondition(converted[2] is Testing.ConditionTrait)
  let empty = try checkedTraits([])
  precondition(empty.isEmpty)
  do {
    _ = try checkedTraits([existing, Unsupported(), existing, Unsupported()])
    preconditionFailure("Unsupported erased traits were silently dropped")
  }
  catch let error as UnsupportedTestingTraits {
    precondition(error.positions == [1, 3])
    precondition(error.typeNames.count == 2 && error.typeNames.allSatisfy { $0.contains("Unsupported") })
  }
  print("PASS: erased conversion preserves order/duplicates, rejects unsupported entries, and never evaluates conditions")
}

private func checkInference() {
  let sync = example(.enabled(if: true)) {}
  let async = example(.enabled { true }) { await Task.yield() }
  let imported = example(Testing.ConditionTrait.requiresService) {}
  let mixed = example(.enabled(if: true), Testing.ConditionTrait.requiresService,
                      SharedCondition()) { await Task.yield() }
  precondition(sync == .sync)
  precondition(async == .async)
  precondition(imported == .sync)
  precondition(mixed == .async)
  // Body inference cannot enforce trait execution compatibility: a sync body
  // can still accept an async-only trait. The real runner must preflight it.
}

private struct LegacyTrait: ExampleTrait {}

private struct HookCondition: SyncConditionTrait, TraitApplicability {
  var traitTargets: TraitTargets { .hooks }
  func evaluateSynchronously() throws -> Bool { true }
}

private func checkContextAndApplicability() {
  let contexts = makeProbeContexts(for: SharedScope())
  let root = contexts[0]
  let first = contexts[1]
  let second = contexts[2]
  let firstHook = contexts[3]
  let secondHook = contexts[4]
  precondition(first.element.path == second.element.path)
  precondition(first.element.id != second.element.id)
  precondition(first.isInherited && first.declaredTraits.isEmpty)
  precondition(first.effectiveTraits[0].id == root.attachment.id)
  precondition(first.effectiveTraits[0].trait is SharedScope)
  precondition(firstHook.element.id == secondHook.element.id)
  precondition(firstHook.invocationID != secondHook.invocationID)
  precondition(firstHook.lifecycleElement.id == first.element.id)
  precondition(firstHook.element.path != firstHook.path)
  precondition(!firstHook.isInherited)
  for kind in [TraitElement.Kind.group, .example, .hook(.afterEach)] {
    precondition(probeApplicability(LegacyTrait(), to: kind))
    precondition(probeApplicability(SharedCondition(), to: kind))
  }
  precondition(probeApplicability(HookCondition(), to: .hook(.afterAll)))
  precondition(!probeApplicability(HookCondition(), to: .example))
  precondition(!probeApplicability(HookCondition(), to: .group))
  let recursive: any ScopeTrait = SharedScope()
  precondition(!recursive.providesScope(for: root))
  precondition(recursive.providesScope(for: first))
  precondition(recursive.providesScope(for: firstHook))
  let localContexts = makeProbeContexts(for: SyncScope())
  let local: any ScopeTrait = SyncScope()
  precondition(local.providesScope(for: localContexts[0]))
  precondition(!local.providesScope(for: localContexts[1]))
  let imported: any GroupTrait = Testing.ConditionTrait.requiresService
  precondition(imported.isRecursive)
  let defaultGroup: any GroupTrait = SharedDefaultGroup()
  precondition(!defaultGroup.isRecursive)
}

private func checkScopes() async throws {
  let traits: [any TraitProbeCore.Trait] = [SyncScope(), AsyncScope(), SharedScope()]
  for trait in traits {
    if let scope = trait as? any SyncScopeTrait {
      try scope.provideScope(for: context) {}
    }
    if let scope = trait as? any AsyncScopeTrait {
      try await scope.provideScope(for: context) {}
    }
  }
  let shared: any AsyncScopeTrait = SharedScope()
  precondition(!Environment.isBound)
  try await shared.provideScope(for: context) {
    precondition(Environment.isBound)
    await Task.yield()
    precondition(Environment.isBound)
  }
  precondition(!Environment.isBound)
}

// A deliberately non-Sendable value stays on the main actor through both
// existential scope calls, as AppKit fixture values must be able to do.
private final class LocalValue {
  var count = 0
}

@MainActor
private func checkMainActorScopes() async throws {
  let value = LocalValue()
  let sync: any SyncMainScopeTrait = SyncMainScope()
  try sync.provideScope(for: context) { value.count += 1 }
  let async: any AsyncMainScopeTrait = AsyncMainScope()
  try await async.provideScope(for: context) {
    await Task.yield()
    value.count += 1
  }
  precondition(value.count == 2)
}

@main
struct ProbeMain {
  static func main() async throws {
    try await checkConditions()
    try checkErasedConversion()
    checkInference()
    checkContextAndApplicability()
    try await checkScopes()
    try await checkMainActorScopes()
    try await checkLifecycleProbes(importedCondition: Testing.ConditionTrait.disabled(
      sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column)))
    print("PASS: dispatch, inference, context, applicability, main-actor scopes, and dual conformance")
  }
}
