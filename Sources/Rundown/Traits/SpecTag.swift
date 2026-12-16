/// A named tag declared with `@SpecTag` and used to select examples.
public struct SpecTag: Hashable, Sendable {
  /// The declared member's name, including any namespace nested inside `SpecTag`.
  public let name: String

  private init(name: String) {
    self.name = name
  }

  /// Constructs the tag named by a generated `@SpecTag` accessor.
  /// Declare tags with the macro rather than calling this function directly.
  public static func __fromStaticMember(_ name: String) -> Self {
    .init(name: name)
  }

  /// A trait that associates tags with an example, group, or hook.
  public struct List: MetadataTrait {
    public let tags: Set<SpecTag>

    public init(_ tags: Set<SpecTag>) {
      self.tags = tags
    }

    public var traitMetadata: TraitMetadata { .init(tags: tags) }
  }
}

public extension Trait where Self == SpecTag.List {
  static func tags(_ tags: SpecTag...) -> Self { .init(Set(tags)) }
}
