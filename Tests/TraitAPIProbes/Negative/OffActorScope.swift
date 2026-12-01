import TraitProbeCore

func invalid(_ scope: any SyncMainScopeTrait, context: Context) throws {
  try scope.provideScope(for: context) {} // expected-error: call to main actor-isolated.*in a synchronous nonisolated context
}
