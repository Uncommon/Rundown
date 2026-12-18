import RundownSwiftTesting
import Testing

extension Testing.Trait where Self == Testing.ConditionTrait {
  static var requiresService: Self { .enabled(if: true) }
}

func invalid() {
  let _: It<SyncCall> = it("uses a Testing-only shorthand", .requiresService) {} // expected-error: (has no member.*requiresService|reference to member.*requiresService.*cannot be resolved)
}
