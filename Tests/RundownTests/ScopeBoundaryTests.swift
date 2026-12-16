import XCTest
@testable import Rundown

extension MultiRunTests {
  func testGroupScopesEnterOnceWithoutBeingCopiedOntoDescendants() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let contexts = Box([TraitContext]())
      let scope = RecordingScope("shared", log: log, contexts: contexts)
      let group: ExampleGroup<SyncCall> = describe("root", RecordingScope("root", log: log)) {
        context("scoped", scope) {
          it("runs inside the group scope") {
            XCTAssertEqual(ScopeValues.names, ["root", "shared"])
            log.note("first")
          }
          context("nested") {
            it("runs inside the same group scope", scope) {
              XCTAssertEqual(ScopeValues.names, ["root", "shared", "shared"])
              log.note("nested")
            }
          }
        }
        it("runs after the sibling group scope exits") {
          XCTAssertEqual(ScopeValues.names, ["root"])
          log.note("sibling")
        }
      }

      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["root>", "shared>", "first", "shared>", "nested", "<shared",
                                        "<shared", "sibling", "<root"], type)
      XCTAssertEqual(contexts.wrappedValue.map(\.path), [["root", "scoped"],
                                                        ["root", "scoped", "nested", "runs inside the same group scope"]], type)
      XCTAssertEqual(contexts.wrappedValue.map(\.kind), [.group, .example], type)
      XCTAssertTrue(ScopeValues.names.isEmpty, type)
    }
  }

  func testDuplicateScopesKeepTheirLocalDeclarationOrder() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let contexts = Box([TraitContext]())
      let repeated = RecordingScope("repeated", log: log, contexts: contexts)
      let outer = RecordingScope("outer", log: log)
      let inner = RecordingScope("inner", log: log)
      let group: ExampleGroup<SyncCall> = describe("root", outer, repeated, .enabled(if: true), repeated, inner) {
        it("preserves duplicate scope attachments", outer, repeated, repeated, inner) {
          XCTAssertEqual(ScopeValues.names, ["outer", "repeated", "repeated", "inner",
                                            "outer", "repeated", "repeated", "inner"])
          log.note("body")
        }
      }

      try await runner(group)
      let entry = ["outer>", "repeated>", "repeated>", "inner>"]
      let exit = ["<inner", "<repeated", "<repeated", "<outer"]

      XCTAssertEqual(log.wrappedValue, entry + entry + ["body"] + exit + exit, type)
      XCTAssertEqual(contexts.wrappedValue.map(\.path), [["root"], ["root"],
                                                        ["root", "preserves duplicate scope attachments"],
                                                        ["root", "preserves duplicate scope attachments"]], type)
    }
  }

  func testFocusAndExclusionKeepUnselectedScopesOutsideTheRun() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let scope = RecordingScope("unexpected", log: log)
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll("excluded", scope, .excluded) { XCTFail("Excluded hook") }
        context("unfocused", scope) {
          it("remains outside the focused branch", scope) { XCTFail("Unfocused example") }
        }
        context("selected", RecordingScope("group", log: log)) {
          fIt("runs with its local scope", RecordingScope("example", log: log)) { log.note("body") }
          it("remains unfocused", scope) { XCTFail("Unfocused sibling") }
          xContext("excluded", scope) {
            fIt("remains excluded despite focus", scope) { XCTFail("Excluded focus") }
          }
        }
      }

      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["group>", "example>", "body", "<example", "<group"], type)
    }
  }

  func testHookScopeBoundariesFollowEachInvocation() async throws {
    for asynchronous in [false, true] {
      let log = Box([String]())
      let contexts = Box([TraitContext]())

      if asynchronous {
        let group: ExampleGroup<AsyncCall> = await hookBoundaryGroup(log: log, contexts: contexts)
        try await group.run()
      }
      else {
        let group: ExampleGroup<SyncCall> = hookBoundaryGroup(log: log, contexts: contexts)
        try group.run()
      }
      let first = ["each>", "around each>", "local>", "before each", "<local", "first",
                   "local>", "after each", "<local", "<around each", "<each"]
      let second = first.map { $0 == "first" ? "second" : $0 }
      let tail = first.map { $0 == "first" ? "tail" : $0 }
      let peerEntry = ["peer>", "around peer>", "local>", "before peer", "<local"]
      let peerExit = ["local>", "after peer", "<local", "<around peer", "<peer"]
      let expected = [["root>", "local>", "before all", "<local"],
                      peerEntry, first, second, peerExit,
                      peerEntry, tail, peerExit,
                      ["local>", "after all", "<local", "<root"]].flatMap { $0 }

      XCTAssertEqual(log.wrappedValue, expected, "asynchronous: \(asynchronous)")
      let aroundContexts = contexts.wrappedValue.filter { $0.name.hasPrefix("around") }

      XCTAssertEqual(aroundContexts.map(\.path), [["root", "around each peer: wrapper"],
                                                ["root", "nested", "around each: wrapper"],
                                                ["root", "nested", "around each: wrapper"],
                                                ["root", "around each peer: wrapper"],
                                                ["root", "around each: wrapper"]])
      XCTAssertTrue(contexts.wrappedValue.allSatisfy { $0.kind == .hook })
      XCTAssertTrue(ScopeValues.names.isEmpty)
    }
  }
}

@DeAsyncRD
private func hookBoundaryGroup(log: Box<[String]>, contexts: Box<[TraitContext]>) async -> ExampleGroup<AsyncCall> {
  let local = RecordingScope("local", log: log, contexts: contexts)
  let peer = RecordingScope("peer", log: log, contexts: contexts)
  let each = RecordingScope("each", log: log, contexts: contexts)

  @Sendable func record(_ event: String, inside scopes: [String]) {
    XCTAssertEqual(ScopeValues.names, scopes)
    log.note(event)
  }

  let nested: ExampleGroup<SyncCall> = context("nested") {
    it("runs first") { record("first", inside: ["root", "peer", "each"]) }
    it("runs second") { record("second", inside: ["root", "peer", "each"]) }
  }

  return describe("root", RecordingScope("root", log: log)) {
    beforeAll("scoped", local) { record("before all", inside: ["root", "local"]) }
    aroundEach("wrapper", each) { run in
      record("around each>", inside: ["root", "peer", "each"])
      try await run()
      record("<around each", inside: ["root", "peer", "each"])
    }
    aroundEachPeer("wrapper", peer) { run in
      record("around peer>", inside: ["root", "peer"])
      try await run()
      record("<around peer", inside: ["root", "peer"])
    }
    beforeEach("scoped", local) { record("before each", inside: ["root", "peer", "each", "local"]) }
    beforeEachPeer("scoped", local) { record("before peer", inside: ["root", "peer", "local"]) }
    nested
    it("runs outside the nested group") { record("tail", inside: ["root", "peer", "each"]) }
    afterEach("scoped", local) { record("after each", inside: ["root", "peer", "each", "local"]) }
    afterEachPeer("scoped", local) { record("after peer", inside: ["root", "peer", "local"]) }
    afterAll("scoped", local) { record("after all", inside: ["root", "local"]) }
  }
}
