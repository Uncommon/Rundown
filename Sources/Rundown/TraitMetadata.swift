/// Comments, tags, and a declaration location describing a trait, independent of its test host.
public struct TraitMetadata: Sendable {
  public let comments: [String]
  public let tags: Set<SpecTag>
  public let sourceLocation: DeclarationLocation?

  public init(comments: [String] = [], tags: Set<SpecTag> = [], sourceLocation: DeclarationLocation? = nil) {
    self.comments = comments
    self.tags = tags
    self.sourceLocation = sourceLocation
  }
}

/// A trait that supplies comments, tags, and a declaration location through `traitMetadata`.
/// The separate property lets traits keep their framework-specific comment
/// and source-location types.
public protocol MetadataTrait: Trait {
  var traitMetadata: TraitMetadata { get }
}
