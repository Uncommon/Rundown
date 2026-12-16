/// A case-sensitive tag name used to select examples.
public struct Tag: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
  public let rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public init(stringLiteral value: String) {
    rawValue = value
  }

  /// A trait that adds tags to an example or to all examples inside a group.
  public struct List: MetadataTrait {
    public let tags: Set<Tag>

    public init(_ tags: Set<Tag>) {
      self.tags = tags
    }

    public var traitMetadata: TraitMetadata { .init(tags: tags) }
  }
}

public extension Trait where Self == Tag.List {
  static func tags(_ tags: Tag...) -> Self { .init(Set(tags)) }
}
