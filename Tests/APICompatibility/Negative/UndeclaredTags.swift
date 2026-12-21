import Rundown

func invalidTag() {
  let _: Rundown.SpecTag = .fats // expected-error: has no member 'fats'
  let _: It<SyncCall> = it("rejects a string tag", .tags("fast")) {} // expected-error: cannot convert value of type 'String' to expected argument type '.*SpecTag'
  let group: ExampleGroup<SyncCall> = describe("root") { it("runs") {} }
  _ = group.withTagFilter(["fast"]) // expected-error: cannot convert value of type '.*String.*' to expected (argument|element) type '.*SpecTag.*'
}
