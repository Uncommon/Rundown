/// Test-host-independent metadata for a trait attachment.
public struct TraitMetadata: Sendable {
  public let comments: [String]
  public let sourceLocation: DeclarationLocation?

  public init(comments: [String] = [], sourceLocation: DeclarationLocation? = nil) {
    self.comments = comments
    self.sourceLocation = sourceLocation
  }
}

/// Supplies native metadata without imposing a `comments` or `sourceLocation`
/// requirement that would conflict with Swift Testing's value types.
public protocol MetadataTrait: Trait {
  var traitMetadata: TraitMetadata { get }
}
