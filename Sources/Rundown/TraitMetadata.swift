/// Comments and a declaration location describing a trait, independent of its test host.
public struct TraitMetadata: Sendable {
  public let comments: [String]
  public let sourceLocation: DeclarationLocation?

  public init(comments: [String] = [], sourceLocation: DeclarationLocation? = nil) {
    self.comments = comments
    self.sourceLocation = sourceLocation
  }
}

/// A trait that supplies comments and a declaration location through `traitMetadata`.
/// The separate property lets traits keep their framework-specific comment
/// and source-location types.
public protocol MetadataTrait: Trait {
  var traitMetadata: TraitMetadata { get }
}
