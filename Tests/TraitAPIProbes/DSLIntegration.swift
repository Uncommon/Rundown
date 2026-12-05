// Temporary bridge into the unchanged, built Rundown DSL. No production
// conformance is installed; this module is emitted only into the probe scratch.
import Rundown
import Testing
import TraitProbeIntegration

extension Testing.ConditionTrait: Rundown.Trait {}
extension TraitProbeIntegration.SharedCondition: Rundown.Trait {}
