import XCTest
@testable import Rundown

private extension Rundown.Tag {
  @Rundown.Tag static var service: Self
  @Rundown.Tag static var root: Self
  @Rundown.Tag static var unrelated: Self
  @Rundown.Tag static var fast: Self
  @Rundown.Tag static var other: Self
  @Rundown.Tag static var slow: Self
  @Rundown.Tag static var FAST: Self
  @Rundown.Tag static var missing: Self
  @Rundown.Tag static var all: Self
  @Rundown.Tag static var first: Self
  @Rundown.Tag static var second: Self
  @Rundown.Tag static var inherited: Self
  @Rundown.Tag static var selected: Self

  enum Network {
    @Rundown.Tag static var fast: Rundown.Tag
    @Rundown.Tag static var `default`: Rundown.Tag
  }
}

private extension Rundown.Tag.Network {
  @Rundown.Tag static var slow: Rundown.Tag
}

private struct ServiceTags: MetadataTrait {
  var traitMetadata: TraitMetadata { .init(tags: [.service]) }
}

final class TagDeclarationTests: XCTestCase {
  func testTagNamesPreserveNamespacesAndEscapedIdentifiers() {
    XCTAssertEqual(Rundown.Tag.fast.name, "fast")
    XCTAssertEqual(Rundown.Tag.Network.fast.name, "Network.fast")
    XCTAssertEqual(Rundown.Tag.Network.default.name, "Network.default")
    XCTAssertEqual(Rundown.Tag.Network.slow.name, "Network.slow")
    XCTAssertNotEqual(Rundown.Tag.fast, Rundown.Tag.Network.fast)
  }
}

extension MultiRunTests {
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
      for tags: Set<Rundown.Tag> in [[], [.missing]] {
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
