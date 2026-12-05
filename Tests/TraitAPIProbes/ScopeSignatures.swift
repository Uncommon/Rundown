// Callback compatibility sketches for later scope work, not Rundown APIs.
// No context, inheritance, or boundary-selection policy is modeled.
public protocol SyncScopeTrait: Sendable {
  func provideScope(performing body: SyncBody) throws
}

public protocol AsyncScopeTrait: Sendable {
  func provideScope(performing body: AsyncBody) async throws
}

public protocol SyncMainScopeTrait: Sendable {
  @MainActor
  func provideScope(performingOnMainActor body: SyncMainBody) throws
}

public protocol AsyncMainScopeTrait: Sendable {
  @MainActor
  func provideScope(performingOnMainActor body: AsyncMainBody) async throws
}

public struct MultiScope: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  public init() {}

  public func provideScope(performing body: SyncBody) throws { try body() }

  public func provideScope(performing body: AsyncBody) async throws { try await body() }

  @MainActor
  public func provideScope(performingOnMainActor body: SyncMainBody) throws { try body() }

  @MainActor
  public func provideScope(performingOnMainActor body: AsyncMainBody) async throws { try await body() }
}
