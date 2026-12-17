import os
import RundownSwiftTesting
import Testing

private extension Tag {
  @Tag static var borrowed: Self
  @Tag static var sharedIdentity: Self
  @Tag static var hostOnly: Self
  @Tag static var `default`: Self

  enum TagCompatibility {
    @Tag static var sharedIdentity: Tag
  }
}

private extension SpecTag {
  @SpecTag static var nativeOnly: Self
  @SpecTag static var sharedIdentity: Self
  @SpecTag static var unused: Self

  enum TagCompatibility {
    @SpecTag static var sharedIdentity: SpecTag
  }
}

struct TagTraitTests: Rundown.Suite {
  @Test func importedIdentitiesMatchNativeDeclarationsAndPreserveNamespaces() {
    #expect(SpecTag(Tag.sharedIdentity) == SpecTag.sharedIdentity)
    #expect(SpecTag(Tag.TagCompatibility.sharedIdentity) == SpecTag.TagCompatibility.sharedIdentity)
    #expect(SpecTag(Tag.sharedIdentity) != SpecTag(Tag.TagCompatibility.sharedIdentity))
    #expect(SpecTag(Tag.default).name == "default")
  }

  @Test func metadataKeepsTheOriginalListAndTraitsRetainTheForeignValue() {
    let original: Tag.List = .tags(Tag.borrowed, Tag.TagCompatibility.sharedIdentity, Tag.borrowed)
    let metadata: any Rundown.MetadataTrait = original
    let group: ExampleGroup<SyncCall> = describe("root", original) { it("retains its trait") {} }

    #expect(original.tags == [Tag.borrowed, Tag.TagCompatibility.sharedIdentity, Tag.borrowed])
    #expect((group.traits.first as? Tag.List)?.tags == original.tags)
    #expect(metadata.traitMetadata.tags == [SpecTag(Tag.borrowed), SpecTag(Tag.TagCompatibility.sharedIdentity)])
    #expect(metadata.traitMetadata.comments == original.comments.map(\.rawValue))
    #expect(metadata.traitMetadata.sourceLocation == nil)
  }

  @Test(.tags(.hostOnly), arguments: [false, true])
  func shorthandAndImportedFiltersSelectExamplesWithoutChangingHostTags(nativeFilter: Bool) throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      beforeEach("required", .tags(.hostOnly)) { events.withLock { $0.append("setup") } }
      context("borrowed group", .tags(.borrowed)) {
        it("inherits the imported tag") { events.withLock { $0.append("group") } }
      }
      it("has a native tag", .tags(.nativeOnly)) { events.withLock { $0.append("native") } }
      it("has both kinds", .tags(.borrowed), .tags(.nativeOnly)) { events.withLock { $0.append("both") } }
      it("has no tags") { Issue.record("Unmatched example ran") }
    }
    let filtered = nativeFilter ? group.includingTags([SpecTag(Tag.borrowed)])
      : group.includingTags([Tag.borrowed])

    try spec { filtered }
    #expect(events.withLock { $0 } == ["setup", "group", "setup", "both"])
    #expect(Test.current?.tags.contains(.hostOnly) == true)
    #expect(Test.current?.tags.contains(.borrowed) == false)
  }

  @Test func emptyFactoriesAndFiltersRemainUnambiguousWithBothModulesImported() throws {
    let native: SpecTag.List = .tags()
    let imported: Tag.List = .tags()
    let emptyImportedFilter: Set<Tag> = []
    let group: ExampleGroup<SyncCall> = describe("root", native, imported) {
      beforeAll { Issue.record("Unmatched setup ran") }
      it("remains unselected", .tags()) { Issue.record("Unmatched example ran") }
    }

    #expect(native.tags.isEmpty)
    #expect(imported.tags.isEmpty)
    try spec { group.includingTags([]) }
    try spec { group.includingTags(emptyImportedFilter) }
  }

  @Test func filtersCanCombineNativeAndConvertedImportedTags() throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      it("has an imported tag", .tags(.borrowed)) { events.withLock { $0.append("imported") } }
      it("has a native tag", .tags(.nativeOnly)) { events.withLock { $0.append("native") } }
      it("does not match", .tags(.unused)) { Issue.record("Unmatched example ran") }
    }

    try spec { group.includingTags([SpecTag.nativeOnly, SpecTag(Tag.borrowed)]) }
    #expect(events.withLock { $0 } == ["imported", "native"])
  }
}
