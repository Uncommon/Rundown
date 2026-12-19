import XCTest
@testable import Rundown

private extension SpecTag {
  @SpecTag static var service: Self
  @SpecTag static var root: Self
  @SpecTag static var unrelated: Self
  @SpecTag static var fast: Self
  @SpecTag static var other: Self
  @SpecTag static var slow: Self
  @SpecTag static var FAST: Self
  @SpecTag static var missing: Self
  @SpecTag static var all: Self
  @SpecTag static var first: Self
  @SpecTag static var second: Self
  @SpecTag static var inherited: Self
  @SpecTag static var selected: Self

  enum Network {
    @SpecTag static var fast: SpecTag
    @SpecTag static var `default`: SpecTag
  }
}

private extension SpecTag.Network {
  @SpecTag static var slow: SpecTag
}

private struct ServiceTags: MetadataTrait {
  var traitMetadata: TraitMetadata { .init(tags: [.service]) }
}

final class SpecTagDeclarationTests: XCTestCase {
  func testTagNamesPreserveNamespacesAndEscapedIdentifiers() {
    XCTAssertEqual(SpecTag.fast.name, "fast")
    XCTAssertEqual(SpecTag.Network.fast.name, "Network.fast")
    XCTAssertEqual(SpecTag.Network.default.name, "Network.default")
    XCTAssertEqual(SpecTag.Network.slow.name, "Network.slow")
    XCTAssertNotEqual(SpecTag.fast, SpecTag.Network.fast)
  }
}

extension MultiRunTests {
  func testGroupsReturnedByBuildersRetainTheirTagFilters() async throws {
    try await useAllRunners { runner, type in
      for tags: Set<SpecTag> in [[.first], []] {
        let log = Box([String]())

        func filteredBody() -> ExampleGroup<SyncCall> {
          describe("helper") {
            beforeAll { log.note("setup") }
            it("matches the requested tag", .tags(.first)) { log.note("first") }
            it("does not match the requested tag", .tags(.second)) { log.note("second") }
            afterAll { log.note("cleanup") }
          }.includingTags(tags)
        }
        let group: ExampleGroup<SyncCall> = describe("root", builder: filteredBody)

        try await runner(group)
        XCTAssertEqual(log.wrappedValue, tags.isEmpty ? [] : ["setup", "first", "cleanup"], type)
      }
    }
  }

  func testTagFilteringKeepsMatchingLifecyclesAndCombinesGroupTags() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let fixture = Fixture { log.note("fixture"); return 1 } cleanup: { _ in log.note("fixture cleanup") }
      let group: ExampleGroup<SyncCall> = describe("root", .tags(.root)) {
        beforeAll { log.note("setup") }
        beforeEach("required", .tags(.unrelated)) { log.note("before") }
        context("tagged group", .tags(.fast, .fast)) {
          it("inherits its group's tag") { log.note("inherited") }
          context("nested", .tags(.other)) {
            it("retains the ancestor's tag") { log.note("nested") }
          }
        }
        context("unmatched", .tags(.slow), .enabled { XCTFail("Unmatched condition"); return true }) {
          beforeAll { XCTFail("Unmatched setup") }
          it("remains unselected") { XCTFail("Unmatched body") }
        }
        it("matches its custom metadata", ServiceTags(), using: fixture) { _ in log.note("custom") }
        it("uses case-sensitive names", .tags(.FAST)) { XCTFail("Case-insensitive match") }
        it("has no matching tags") { XCTFail("Untagged example") }
        afterEach { log.note("after") }
        afterAll { log.note("cleanup") }
      }

      try await runner(group.includingTags([.fast, .service]))
      XCTAssertEqual(log.wrappedValue, ["setup", "before", "inherited", "after",
                                        "before", "nested", "after", "before", "fixture",
                                        "custom", "fixture cleanup", "after", "cleanup"], type)
    }
  }

  func testTagFilteringWithNoMatchesEntersNoConditionsScopesOrHooks() async throws {
    try await useAllRunners { runner, type in
      for tags: Set<SpecTag> in [[], [.missing]] {
        let log = Box([String]())
        let group: ExampleGroup<SyncCall> = describe("root", RecordingScope("unexpected", log: log),
                                                   .enabled { XCTFail("Unmatched root condition"); return true }) {
          beforeAll { XCTFail("Unmatched root setup") }
          it("remains unselected", .tags(.fast)) { XCTFail("Unmatched body") }
          afterAll { XCTFail("Unmatched root cleanup") }
        }

        try await runner(group.includingTags(tags))
        XCTAssertTrue(log.wrappedValue.isEmpty, type)
      }
    }
  }

  func testTagFilteringIntersectsFocusAndExclusionWithoutFallingBack() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll { log.note("setup") }
        fIt("matches both focus and tags", .tags(.fast)) { log.note("focused") }
        fIt("has focus but not the requested tag", .tags(.slow)) { XCTFail("Unmatched focus") }
        it("has the tag but no focus", .tags(.fast)) { XCTFail("Unfocused match") }
        xContext("excluded", .tags(.fast)) {
          fIt("stays excluded") { XCTFail("Excluded focus") }
        }
      }

      try await runner(group.includingTags([.fast]))
      XCTAssertEqual(log.wrappedValue, ["setup", "focused"], type)
      log.wrappedValue = []
      try await runner(group.includingTags([.missing]))
      XCTAssertTrue(log.wrappedValue.isEmpty, type)
    }
  }

  func testTagFiltersRemainLocalToCopiesAcrossRenamingAndConversion() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root", .tags(.all)) {
        it("has the first tag", .tags(.first)) { log.note("first") }
        it("has the second tag", .tags(.second)) { log.note("second") }
      }
      let first = group.includingTags([.first]).named("renamed")

      try await runner(first)
      try await runner(first.includingTags([.second]))
      try await runner(group.includingTags([.all]))
      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["first", "second", "first", "second", "first", "second"], type)
    }
  }

  func testNestedTagFiltersSeeAncestorTagsAndIntersectWithOuterFilters() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let nested: ExampleGroup<SyncCall> = describe("helper") {
        it("matches both filters", .tags(.fast)) { log.note("body") }
        it("matches only the inner filter") { XCTFail("Unmatched outer filter") }
      }
      let group: ExampleGroup<SyncCall> = describe("root", .tags(.inherited)) {
        nested.includingTags([.inherited])
      }

      try await runner(group.includingTags([.fast]))
      XCTAssertEqual(log.wrappedValue, ["body"], type)
    }
  }
}

@MainActor
final class MainActorTagFilteringTests: Rundown.TestCase {
  func testTagFilteringPreservesMainActorIsolationInBothModes() async throws {
    var values: [String] = []
    let synchronous: ExampleGroup<SyncMainCall> = describe("sync") {
      beforeEach { MainActor.assertIsolated() }
      it("matches", .tags(.selected)) { values.append("sync") }
      it("does not match") { XCTFail("Unmatched sync example") }
    }
    let asynchronous: ExampleGroup<AsyncMainCall> = describe("async") {
      beforeEach { MainActor.assertIsolated() }
      it("matches", .tags(.selected)) {
        await Task.yield()
        values.append("async")
      }
      it("does not match") { XCTFail("Unmatched async example") }
    }

    try synchronous.includingTags([.selected]).runActivity(under: self)
    try await asynchronous.includingTags([.selected]).run()
    XCTAssertEqual(values, ["sync", "async"])
  }
}
