import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Generates a tag accessor whose identity is its declared member path.
public struct SpecTagMacro: AccessorMacro {
  public static func expansion(of node: AttributeSyntax,
                               providingAccessorsOf declaration: some DeclSyntaxProtocol,
                               in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
    guard let property = declaration.as(VariableDeclSyntax.self),
          property.bindingSpecifier.tokenKind == .keyword(.var),
          property.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
          property.bindings.count == 1,
          let binding = property.bindings.first,
          let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
          binding.initializer == nil, binding.accessorBlock == nil
    else {
      throw MacroExpansionErrorMessage("@Rundown.SpecTag requires a static var without an initializer or accessors")
    }

    var path: [String] = []
    for ancestor in context.lexicalContext.reversed() {
      if let extensionDecl = ancestor.as(ExtensionDeclSyntax.self) {
        guard let components = typePath(extensionDecl.extendedType)
        else { throw MacroExpansionErrorMessage("@Rundown.SpecTag requires an extension of Rundown.SpecTag or a nested type") }
        path += components
      }
      else if let type = ancestor.as(EnumDeclSyntax.self) { path.append(name(type.name)) }
      else if let type = ancestor.as(StructDeclSyntax.self) { path.append(name(type.name)) }
      else if let type = ancestor.as(ClassDeclSyntax.self) { path.append(name(type.name)) }
      else {
        throw MacroExpansionErrorMessage("@Rundown.SpecTag requires an extension of Rundown.SpecTag or a nested type")
      }
    }
    if path.starts(with: ["Rundown", "SpecTag"]) { path.removeFirst(2) }
    else if path.first == "SpecTag" { path.removeFirst() }
    else {
      throw MacroExpansionErrorMessage("@Rundown.SpecTag requires an extension of Rundown.SpecTag or a nested type")
    }

    guard let type = binding.typeAnnotation?.type,
          let declaredType = typePath(type),
          declaredType == ["SpecTag"] || declaredType == ["Rundown", "SpecTag"]
            || (declaredType == ["Self"] && path.isEmpty)
    else {
      throw MacroExpansionErrorMessage("@Rundown.SpecTag requires type Rundown.SpecTag, or Self directly inside SpecTag")
    }
    path.append(name(identifier.identifier))
    let tagName = path.joined(separator: ".")

    return ["get { Rundown.SpecTag.__fromStaticMember(\(literal: tagName)) }"]
  }

  private static func name(_ token: TokenSyntax) -> String {
    String(token.text.filter { $0 != "`" })
  }

  private static func typePath(_ type: TypeSyntax) -> [String]? {
    if let identifier = type.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
      return [name(identifier.name)]
    }
    if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
       let base = typePath(member.baseType) {
      return base + [name(member.name)]
    }
    return nil
  }
}
