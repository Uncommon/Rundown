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
  @SpecTag static var rundownOnly: Self
  @SpecTag static var sharedIdentity: Self
  @SpecTag static var unused: Self

  enum TagCompatibility {
    @SpecTag static var sharedIdentity: SpecTag
  }
}

private final class TagFixtureValue {
  let id: Int
  var uses = 0

  init(id: Int) { self.id = id }
}

struct TagTraitTests: Rundown.Suite {
  @Test func concurrentAsyncSelectionReusesTheTreeWithFreshFixtures() async throws {
    let state = OSAllocatedUnfairLock(initialState: (made: 0, cleaned: [Int](), bodies: [String]()))
    let fixture = AsyncFixture {
      await Task.yield()

      let id = state.withLock { state in
        state.made += 1
        return state.made
      }

      return TagFixtureValue(id: id)
    } cleanup: { value in
      let id = value.id

      #expect(value.uses == 1)
      state.withLock { $0.cleaned.append(id) }
    }
    let group: ExampleGroup<AsyncCall> = describe("concurrent tags", .concurrent) {
      it("matches the Rundown tag", .tags(.rundownOnly), using: fixture) { value in
        await Task.yield()
        value.uses += 1
        state.withLock { $0.bodies.append("rundown") }
      }
      it("matches the Swift Testing tag", .tags(.borrowed), using: fixture) { value in
        await Task.yield()
        value.uses += 1
        state.withLock { $0.bodies.append("swiftTesting") }
      }
      it("remains unselected", .tags(.unused), using: fixture) { _ in Issue.record("Unmatched example ran") }
    }

    try await spec { group.withTagFilter([SpecTag.rundownOnly, Tag.borrowed]) }
    try await spec { group.withTagFilter([Tag.borrowed]) }
    #expect(state.withLock { $0.made } == 3)
    #expect(state.withLock { $0.cleaned.sorted() } == [1, 2, 3])
    #expect(state.withLock { $0.bodies.sorted() } == ["rundown", "swiftTesting", "swiftTesting"])
  }

  @Test func swiftTestingTagsMatchSpecTagDeclarationsAndPreserveNamespaces() {
    #expect(SpecTag(Tag.sharedIdentity) == SpecTag.sharedIdentity)
    #expect(SpecTag(Tag.TagCompatibility.sharedIdentity) == SpecTag.TagCompatibility.sharedIdentity)
    #expect(SpecTag(Tag.sharedIdentity) != SpecTag(Tag.TagCompatibility.sharedIdentity))
    #expect(SpecTag(Tag.default).name == "default")
  }

  @Test func metadataKeepsTheOriginalListAndTraitsRetainTheSwiftTestingValue() {
    let original: Tag.List = .tags(Tag.borrowed, Tag.TagCompatibility.sharedIdentity, Tag.borrowed)
    let metadata: any Rundown.MetadataTrait = original
    let group: ExampleGroup<SyncCall> = describe("root", original) { it("retains its trait") {} }
    let shorthand: It<SyncCall> = it("retains a Swift Testing tag list", .tags(Tag.borrowed, Tag.borrowed)) {}

    #expect(original.tags == [Tag.borrowed, Tag.TagCompatibility.sharedIdentity, Tag.borrowed])
    #expect((group.traits.first as? Tag.List)?.tags == original.tags)
    #expect((shorthand.traits.first as? Tag.List)?.tags == [Tag.borrowed, Tag.borrowed])
    #expect(metadata.traitMetadata.tags == [SpecTag(Tag.borrowed), SpecTag(Tag.TagCompatibility.sharedIdentity)])
    #expect(metadata.traitMetadata.comments == original.comments.map(\.rawValue))
    #expect(metadata.traitMetadata.sourceLocation == nil)
  }

  @Test(.tags(.hostOnly), arguments: [false, true])
  func bothTagFilterTypesSelectExamplesWithoutChangingHostTags(useSpecTags: Bool) throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      beforeEach("required", .tags(.hostOnly)) { events.withLock { $0.append("setup") } }
      context("borrowed group", .tags(.borrowed)) {
        it("inherits the Swift Testing tag") { events.withLock { $0.append("group") } }
      }
      it("has a Rundown tag", .tags(.rundownOnly)) { events.withLock { $0.append("rundown") } }
      it("has both kinds", .tags(.borrowed), .tags(.rundownOnly)) { events.withLock { $0.append("both") } }
      it("has no tags") { Issue.record("Unmatched example ran") }
    }
    let filtered = useSpecTags ? group.withTagFilter([SpecTag(Tag.borrowed)])
      : group.withTagFilter([Tag.borrowed])

    try spec { filtered }
    #expect(events.withLock { $0 } == ["setup", "group", "setup", "both"])
    #expect(Test.current?.tags.contains(.hostOnly) == true)
    #expect(Test.current?.tags.contains(.borrowed) == false)
  }

  @Test func emptyFactoriesAndFiltersRemainUnambiguousWithBothModulesImported() throws {
    let specTags: SpecTag.List = .tags()
    let testingTags: Tag.List = .tags()
    let emptyTestingFilter: Set<Tag> = []
    let group: ExampleGroup<SyncCall> = describe("root", specTags, testingTags) {
      beforeAll { Issue.record("Unmatched setup ran") }
      it("remains unselected", .tags()) { Issue.record("Unmatched example ran") }
    }

    #expect(specTags.tags.isEmpty)
    #expect(testingTags.tags.isEmpty)
    try spec { group.withTagFilter([]) }
    try spec { group.withTagFilter(emptyTestingFilter) }
  }

  @Test func filtersCanCombineDeclaredAndConvertedSpecTags() throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      it("has a Swift Testing tag", .tags(.borrowed)) { events.withLock { $0.append("swiftTesting") } }
      it("has a Rundown tag", .tags(.rundownOnly)) { events.withLock { $0.append("rundown") } }
      it("does not match", .tags(.unused)) { Issue.record("Unmatched example ran") }
    }

    try spec { group.withTagFilter([SpecTag.rundownOnly, SpecTag(Tag.borrowed)]) }
    #expect(events.withLock { $0 } == ["swiftTesting", "rundown"])
  }

  @Test func mixedListsNormalizeIdentitiesAndRetainMatchingLifecycles() throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let mixed: SpecTag.List = .tags(SpecTag.sharedIdentity, Tag.sharedIdentity,
                                    Tag.TagCompatibility.sharedIdentity, SpecTag.sharedIdentity)
    let group: ExampleGroup<SyncCall> = describe("root") {
      beforeEach { events.withLock { $0.append("setup") } }
      it("matches the Rundown tag", .tags(.rundownOnly)) { events.withLock { $0.append("rundown") } }
      context("mixed group", .tags(SpecTag.unused, Tag.borrowed)) {
        it("inherits the Swift Testing tag") { events.withLock { $0.append("group") } }
      }
      it("matches both kinds", .tags(SpecTag.rundownOnly, Tag.borrowed)) { events.withLock { $0.append("both") } }
      it("does not match", .tags(.unused)) { Issue.record("Unmatched example ran") }
      afterEach { events.withLock { $0.append("cleanup") } }
    }

    #expect(mixed.tags == [SpecTag.sharedIdentity, SpecTag.TagCompatibility.sharedIdentity])
    try spec { group.withTagFilter([SpecTag.rundownOnly, Tag.borrowed]) }
    #expect(events.withLock { $0 } == ["setup", "rundown", "cleanup", "setup", "group", "cleanup",
                                     "setup", "both", "cleanup"])
  }

  @Test func mixedValueArraysCanBeReusedAndAnEmptyArraySelectsNothing() throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let tags: [any SpecTagConvertible] = [SpecTag.rundownOnly, Tag.borrowed]
    let empty: [any SpecTagConvertible] = []
    let group: ExampleGroup<SyncCall> = describe("root") {
      beforeAll { events.withLock { $0.append("setup") } }
      it("matches the Rundown tag", .tags(.rundownOnly)) { events.withLock { $0.append("rundown") } }
      it("matches the Swift Testing tag", .tags(.borrowed)) { events.withLock { $0.append("swiftTesting") } }
    }

    try spec { group.withTagFilter(tags) }
    try spec { group.withTagFilter(empty) }
    try spec { group.withTagFilter(tags) }
    #expect(events.withLock { $0 } == ["setup", "rundown", "swiftTesting", "setup", "rundown", "swiftTesting"])
  }
}
