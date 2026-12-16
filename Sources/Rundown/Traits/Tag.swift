/// A named tag declared with `@Rundown.Tag` and used to select examples.
public struct Tag: Hashable, Sendable {
  /// The declared member's name, including any namespace nested inside `Tag`.
  public let name: String

  private init(name: String) {
    self.name = name
  }

  /// Constructs the tag named by a generated `@Rundown.Tag` accessor.
  /// Declare tags with the macro rather than calling this function directly.
  public static func __fromStaticMember(_ name: String) -> Self {
    .init(name: name)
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
