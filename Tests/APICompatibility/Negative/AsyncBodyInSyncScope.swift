import Rundown

func invalid(_ scope: any SyncScopeTrait, context: TraitContext, body: AsyncCall.Callback) throws {
  try scope.provideScope(for: context, performing: body) // expected-error: cannot pass function of type.*async.*to parameter expecting synchronous function type
}
