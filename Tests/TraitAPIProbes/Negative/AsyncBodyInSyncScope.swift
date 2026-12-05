import TraitProbeCore

func invalid(_ scope: any SyncScopeTrait, body: AsyncBody) throws {
  try scope.provideScope(performing: body) // expected-error: cannot pass function of type.*async.*synchronous function type
}
