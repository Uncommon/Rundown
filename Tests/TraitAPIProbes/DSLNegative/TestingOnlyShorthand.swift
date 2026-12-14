import Rundown
import Testing
import TraitProbeIntegration
import TraitProbeDSLIntegration

func invalid() {
  let _: It<SyncCall> = it("uses a Testing-only shorthand", .requiresService) {} // expected-error: (has no member.*requiresService|reference to member.*requiresService.*cannot be resolved)
}
