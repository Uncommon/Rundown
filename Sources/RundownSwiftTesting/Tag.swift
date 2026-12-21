import Rundown
import Testing

extension Testing.Tag: Rundown.SpecTagConvertible {
  public var specTag: Rundown.SpecTag { .init(self) }
}

extension Testing.Tag.List: Rundown.MetadataTrait {
  public var traitMetadata: Rundown.TraitMetadata {
    .init(comments: comments.map(\.rawValue), tags: Set(tags.map(Rundown.SpecTag.init)))
  }
}

public extension Rundown.SpecTag {
  /// Converts a Swift Testing tag, preserving its declared member path.
  /// The result compares equal to a native `SpecTag` declared with the same
  /// name and namespace.
  init(_ tag: Testing.Tag) {
    // The coding key is the serialized identity, with a leading period for a
    // static member. Keep nested namespaces and avoid parsing display text.
    let identity = tag.codingKey.stringValue

    self.init(name: identity.hasPrefix(".") ? String(identity.dropFirst()) : identity)
  }
}

public extension Rundown.Trait where Self == Testing.Tag.List {
  /// Creates a Swift Testing tag-list trait for a Rundown element.
  /// The original order and duplicate entries are retained.
  @_disfavoredOverload
  static func tags(_ first: Testing.Tag, _ remaining: Testing.Tag...) -> Self {
    // The zero-argument call selects Testing's factory rather than this
    // overload. Tag.List's initializer is internal to Testing.
    var list = Testing.Tag.List.tags()

    list.tags = [first] + remaining
    return list
  }
}

public extension ExampleGroup {
  /// Returns a copy selecting examples matching any of the Swift Testing tags.
  /// Uses the same selection rules as filtering with native `SpecTag` values.
  @_disfavoredOverload
  func withTagFilter(_ tags: Set<Testing.Tag>) -> Self {
    withTagFilter(Set(tags.map(Rundown.SpecTag.init)))
  }
}
