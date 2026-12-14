// Only the shared probe value needs a fixture bridge. Testing conditions use
// the conformance implemented in the production integration module.
import RundownSwiftTesting
import Testing
import TraitProbeIntegration

extension TraitProbeIntegration.SharedCondition: Rundown.Trait {}
