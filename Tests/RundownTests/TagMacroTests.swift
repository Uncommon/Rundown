import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

#if canImport(RundownMacros)
import RundownMacros
#endif

@MainActor
final class TagMacroTests: XCTestCase {
  func testRejectsTagsOutsideTheTagNamespace() throws {
#if canImport(RundownMacros)
    assertMacroExpansion("""
      struct Other {
        @Tag static var fast: Rundown.Tag
      }
      """,
      expandedSource: """
      struct Other {
        static var fast: Rundown.Tag
      }
      """,
      diagnostics: [DiagnosticSpec(message: "@Rundown.Tag requires an extension of Rundown.Tag or a nested type",
                                   line: 2, column: 3)],
      macros: ["Tag": TagMacro.self])
#else
    throw XCTSkip("macros are only supported when running tests for the host platform")
#endif
  }

  func testRejectsInstanceProperties() throws {
#if canImport(RundownMacros)
    assertMacroExpansion("""
      extension Rundown.Tag {
        @Tag var fast: Self
      }
      """,
      expandedSource: """
      extension Rundown.Tag {
        var fast: Self
      }
      """,
      diagnostics: [DiagnosticSpec(message: "@Rundown.Tag requires a static var without an initializer or accessors",
                                   line: 2, column: 3)],
      macros: ["Tag": TagMacro.self])
#else
    throw XCTSkip("macros are only supported when running tests for the host platform")
#endif
  }

  func testRejectsAnIncorrectPropertyType() throws {
#if canImport(RundownMacros)
    assertMacroExpansion("""
      extension Rundown.Tag {
        @Tag static var fast: String
      }
      """,
      expandedSource: """
      extension Rundown.Tag {
        static var fast: String
      }
      """,
      diagnostics: [DiagnosticSpec(message: "@Rundown.Tag requires type Rundown.Tag, or Self directly inside Tag",
                                   line: 2, column: 3)],
      macros: ["Tag": TagMacro.self])
#else
    throw XCTSkip("macros are only supported when running tests for the host platform")
#endif
  }
}
