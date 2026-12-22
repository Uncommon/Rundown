import RundownSwiftTesting
import Testing

func invalid(_ specTag: SpecTag, _ testingTag: Tag) {
  let _: SpecTag.List = .tags(specTag, testingTag, "typo") // expected-error: (argument type 'String' does not conform to expected type|cannot convert value of type 'String' to expected argument type).*SpecTagConvertible
  let group: ExampleGroup<SyncCall> = describe("root") { it("runs") {} }
  _ = group.withTagFilter([specTag, testingTag, "typo"]) // expected-error: (argument type 'String' does not conform to expected type|cannot convert value of type 'String' to expected element type).*SpecTagConvertible
}
