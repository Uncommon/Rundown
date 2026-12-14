import TraitProbeCore

func invalid(_ scope: any SyncMainScopeTrait) throws {
  try scope.provideScope {} // expected-error: call to main actor-isolated.*in a synchronous nonisolated context
}
