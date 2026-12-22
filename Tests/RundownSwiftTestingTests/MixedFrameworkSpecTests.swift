import Rundown
import RundownSwiftTesting
import Testing
import XCTest

private struct ExampleFailure: Error {}

private extension Tag {
  @Tag static var activityTag: Self
}

private extension SpecTag {
  @SpecTag static var unselectedActivity: Self
}

@MainActor
private final class ActivityTagValue {
  var used = false
}

struct SwiftTestingWithXCTestImported: Rundown.Suite {
  @Test func namedSyncSpecRecordsTheFullPath() throws {
    try withKnownIssue {
      try spec("Named sync spec") {
        context("nested group") {
          it("throws") { throw ExampleFailure() }
        }
      }
    } matching: { issue in
      issue.error is ExampleFailure
        && issue.comments.map(\.rawValue) == ["Named sync spec, nested group, throws"]
    }
  }

  @Test func namedAsyncSpecRecordsTheFullPath() async throws {
    try await withKnownIssue {
      try await spec("Named async spec") {
        context("nested group") {
          it("throws") {
            await Task.yield()
            throw ExampleFailure()
          }
        }
      }
    } matching: { issue in
      issue.error is ExampleFailure
        && issue.comments.map(\.rawValue) == ["Named async spec, nested group, throws"]
    }
  }
}

@MainActor
final class XCTestWithSwiftTestingImported: Rundown.TestCase {
  func testSwiftTestingTagsFilterBeforePreflightAndKeepTheEnteredLifecycle() throws {
    var events: [String] = []
    let fixture = MainActorFixture {
      MainActor.assertIsolated()
      events.append("make")
      return ActivityTagValue()
    } cleanup: { value in
      XCTAssertTrue(value.used)
      events.append("cleanup")
    }
    let group: ExampleGroup<SyncMainCall> = describe("tagged activity") {
      aroundEach("required", .tags(.unselectedActivity)) { run in
        events.append("enter")
        try run()
        events.append("exit")
      }
      beforeEach { events.append("before") }
      it("uses the selected fixture", .tags(Tag.activityTag), using: fixture) { value in
        MainActor.assertIsolated()
        value.used = true
        events.append("body")
      }
      it("remains unselected", .tags(.unselectedActivity), .enabled {
        await Task.yield()
        XCTFail("Evaluated an unmatched condition")
        return true
      }) { XCTFail("Unmatched example ran") }
      afterEach { events.append("after") }
    }

    try group.withTagFilter([Tag.activityTag]).runActivity(under: self)
    XCTAssertEqual(events, ["enter", "before", "make", "body", "cleanup", "after", "exit"])
  }

  func testSpecReportsToXCTest() throws {
    let options = XCTExpectedFailure.Options()
    options.issueMatcher = { issue in
      issue.associatedError is ExampleFailure
        && issue.compactDescription.hasPrefix("XCTest spec, throws ")
    }
    XCTExpectFailure("The XCTest runner records the thrown error", options: options)

    try spec("XCTest spec") {
      it("throws") { throw ExampleFailure() }
    }
  }
}
