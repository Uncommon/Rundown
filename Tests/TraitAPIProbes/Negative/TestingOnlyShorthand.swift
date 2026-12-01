import TraitProbeCore
import TraitProbeIntegration
import Testing

func invalid() {
  _ = example(.requiresService) {} // expected-error: has no member.*requiresService
}
