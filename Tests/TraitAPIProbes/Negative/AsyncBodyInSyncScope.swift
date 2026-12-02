import TraitProbeCore

func invalid(_ scope: any SyncScopeTrait, context: TraitContext, body: AsyncBody) throws {
  try scope.provideScope(for: context, performing: body) // expected-error: cannot pass function of type.*async.*synchronous function type
}
