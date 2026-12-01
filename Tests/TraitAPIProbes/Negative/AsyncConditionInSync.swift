import TraitProbeCore
import TraitProbeIntegration
import Testing

func invalid(_ condition: Testing.ConditionTrait) throws {
  _ = try requiringSync(condition) // expected-error: does not conform to.*SyncConditionTrait
}
