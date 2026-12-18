import Rundown

func invalid(_ scope: any SyncMainScopeTrait, context: TraitContext) throws {
  try scope.provideScope(for: context, performingOnMainActor: {}) // expected-error: call to main actor-isolated.*in a synchronous nonisolated context
}
