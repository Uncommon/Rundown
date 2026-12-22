/// A value that supplies a tag for mixed tag lists (like from Rundown and
/// Swift Testing) and example filters.
public protocol SpecTagConvertible: Sendable {
  /// The tag whose identity is used for matching and deduplication.
  var specTag: SpecTag { get }
}

/// A named tag declared with `@SpecTag` and used to select examples.
public struct SpecTag: Hashable, SpecTagConvertible {
  /// The declared member's name, including any namespace nested inside `SpecTag`.
  public let name: String

  public var specTag: Self { self }

  package init(name: String) {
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

  /// Creates a Rundown tag list from values of different tag types.
  /// Qualify mixed tag names with their types, such as `SpecTag.fast`.
  @_disfavoredOverload
  static func tags<First: SpecTagConvertible>(_ first: First, _ remaining: any SpecTagConvertible...) -> Self {
    // A generic first parameter lets homogeneous calls prefer their concrete
    // factory instead of becoming ambiguous with this overload.
    .init(Set([first.specTag] + remaining.map(\.specTag)))
  }
}
