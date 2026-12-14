import TraitProbeCore
import TraitProbeIntegration
import Testing

private func acceptsTesting(_ trait: any Testing.TestTrait) {}

private func checkConditions() async throws {
  let imported = Testing.ConditionTrait.enabled(if: true, "existing comment",
                                               sourceLocation: .init(fileID: #fileID, filePath: #filePath,
                                                                     line: #line, column: #column))
  let traits: [any TraitProbeCore.Trait] = [SyncCondition.enabled(if: true),
                                          SyncCondition.disabled(if: false),
                                          AsyncCondition.enabled { true },
                                          AsyncCondition.disabled { false }, imported, SharedCondition()]
  for trait in traits {
    guard let condition = trait as? any AsyncConditionTrait
    else { preconditionFailure("Condition capability was lost") }
    let enabled = try await condition.evaluate()
    precondition(enabled)
  }
  precondition(imported.traitMetadata.comments == ["existing comment"])
  precondition((imported as any TraitProbeCore.Trait) is any AsyncConditionTrait)
  precondition(!((imported as any TraitProbeCore.Trait) is any SyncConditionTrait))
  let disabled = try requiringSync(SyncCondition.disabled())
  precondition(!disabled)
  let importedDisabled = Testing.ConditionTrait.disabled(
    sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  let importedEnabled = try await importedDisabled.evaluate()
  precondition(!importedEnabled)
  let shared = SharedCondition()
  acceptsTesting(shared)
  acceptsTesting(SharedScope())
  precondition(shared.comments.isEmpty)
  precondition(shared.traitMetadata.comments == ["shared condition"])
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

private func checkScopes() async throws {
  let sync: any SyncScopeTrait = MultiScope()
  try sync.provideScope {}
  let async: any AsyncScopeTrait = MultiScope()
  try await async.provideScope {}
  let shared: any AsyncScopeTrait = SharedScope()
  precondition(!Environment.isBound)
  try await shared.provideScope {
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
  let sync: any SyncMainScopeTrait = MultiScope()
  try sync.provideScope { value.count += 1 }
  let async: any AsyncMainScopeTrait = MultiScope()
  try await async.provideScope {
    await Task.yield()
    value.count += 1
  }
  precondition(value.count == 2)
}

@main
struct ProbeMain {
  static func main() async throws {
    try await checkConditions()
    checkInference()
    try await checkScopes()
    try await checkMainActorScopes()
    print("PASS: condition dispatch, factory inference, callback isolation, and dual conformance")
  }
}
