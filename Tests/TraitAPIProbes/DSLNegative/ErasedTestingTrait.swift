import Rundown
import Testing
import TraitProbeDSLIntegration

func invalid(_ trait: any Testing.TestTrait) {
  let _: It<SyncCall> = it("uses an erased Testing trait", trait) {} // expected-error: does not conform to.*Trait
}
