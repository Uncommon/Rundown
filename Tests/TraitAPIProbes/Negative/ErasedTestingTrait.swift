import TraitProbeCore
import TraitProbeIntegration
import Testing

func invalid(_ trait: any Testing.TestTrait) {
  _ = example(trait) {} // expected-error: does not conform to.*Trait
}
