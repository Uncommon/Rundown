/// The element wrapped by a scope, with its path in the current run.
public struct TraitContext: Sendable {
  public enum Kind: Sendable {
    case group, example, hook
  }

  public let kind: Kind
  public let name: String
  /// Enclosing groups followed by this element, in outermost-first order.
  public let path: [String]
  public let declarationLocation: DeclarationLocation?

  init(node: ExampleNode, path: [String]) {
    switch node.kind {
      case .group: kind = .group
      case .example: kind = .example
      case .hook: kind = .hook
    }
    name = node.name
    self.path = path
    declarationLocation = node.declarationLocation
  }
}
