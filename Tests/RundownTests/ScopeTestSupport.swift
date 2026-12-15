import XCTest
@testable import Rundown

enum ScopeValues {
  @TaskLocal static var names: [String] = []
}

struct RecordingScope: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  let name: String
  let log: Box<[String]>
  let contexts: Box<[TraitContext]>
  let flavors: Box<[String]>

  init(_ name: String, log: Box<[String]>, contexts: Box<[TraitContext]> = Box([]),
       flavors: Box<[String]> = Box([])) {
    self.name = name
    self.log = log
    self.contexts = contexts
    self.flavors = flavors
  }

  private func enter(_ context: TraitContext, flavor: String) {
    XCTAssertEqual(ExampleRunner.current?.path, context.path)
    contexts.wrappedValue.append(context)
    flavors.note(flavor)
    log.note("\(name)>")
  }

  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws {
    enter(context, flavor: "sync")
    defer { log.note("<\(name)") }
    try ScopeValues.$names.withValue(ScopeValues.names + [name]) { try body() }
  }

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    enter(context, flavor: "async")
    defer { log.note("<\(name)") }
    try await ScopeValues.$names.withValue(ScopeValues.names + [name]) { try await body() }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws {
    enter(context, flavor: "sync main")
    defer { log.note("<\(name)") }
    try ScopeValues.$names.withValue(ScopeValues.names + [name]) { try body() }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    enter(context, flavor: "async main")
    defer { log.note("<\(name)") }
    try await ScopeValues.$names.withValue(ScopeValues.names + [name]) { try await body() }
  }
}
