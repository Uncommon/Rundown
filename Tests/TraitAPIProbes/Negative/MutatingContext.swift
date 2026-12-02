import TraitProbeCore

func invalid(_ context: inout TraitContext) {
  context.path = [] // expected-error: cannot assign to property:.*path.*let.*constant
}
