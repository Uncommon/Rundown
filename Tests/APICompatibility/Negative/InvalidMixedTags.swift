import RundownSwiftTesting
import Testing

func invalid(_ native: SpecTag, _ imported: Tag) {
  let _: SpecTag.List = .tags(native, imported, "typo") // expected-error: (argument type 'String' does not conform to expected type|cannot convert value of type 'String' to expected argument type).*SpecTagConvertible
  let group: ExampleGroup<SyncCall> = describe("root") { it("runs") {} }
  _ = group.withTagFilter([native, imported, "typo"]) // expected-error: (argument type 'String' does not conform to expected type|cannot convert value of type 'String' to expected element type).*SpecTagConvertible
}
