/// A Swift Testing suite whose Rundown elements run on the main actor.
/// Import `RundownSwiftTesting` to use its `spec` entry points.
@MainActor
public protocol MainActorSuite: Suite, MainActorDSL {}
