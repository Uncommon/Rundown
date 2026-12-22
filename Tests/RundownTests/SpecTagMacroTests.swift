import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

#if canImport(RundownMacros)
import RundownMacros
#endif

@MainActor
final class SpecTagMacroTests: XCTestCase {
  func testRejectsTagsOutsideTheSpecTagNamespace() throws {
#if canImport(RundownMacros)
    assertMacroExpansion("""
      struct Other {
        @SpecTag static var fast: Rundown.SpecTag
      }
      """,
      expandedSource: """
      struct Other {
        static var fast: Rundown.SpecTag
      }
      """,
      diagnostics: [DiagnosticSpec(message: "@Rundown.SpecTag requires an extension of Rundown.SpecTag or a nested type",
                                   line: 2, column: 3)],
      macros: ["SpecTag": SpecTagMacro.self])
#else
    throw XCTSkip("macros are only supported when running tests for the host platform")
#endif
  }

  func testRejectsInstanceProperties() throws {
#if canImport(RundownMacros)
    assertMacroExpansion("""
      extension Rundown.SpecTag {
        @SpecTag var fast: Self
      }
      """,
      expandedSource: """
      extension Rundown.SpecTag {
        var fast: Self
      }
      """,
      diagnostics: [DiagnosticSpec(message: "@Rundown.SpecTag requires a static var without an initializer or accessors",
                                   line: 2, column: 3)],
      macros: ["SpecTag": SpecTagMacro.self])
#else
    throw XCTSkip("macros are only supported when running tests for the host platform")
#endif
  }

  func testRejectsAnIncorrectPropertyType() throws {
#if canImport(RundownMacros)
    assertMacroExpansion("""
      extension Rundown.SpecTag {
        @SpecTag static var fast: String
      }
      """,
      expandedSource: """
      extension Rundown.SpecTag {
        static var fast: String
      }
      """,
      diagnostics: [DiagnosticSpec(message: "@Rundown.SpecTag requires type Rundown.SpecTag, or Self directly inside SpecTag",
                                   line: 2, column: 3)],
      macros: ["SpecTag": SpecTagMacro.self])
#else
    throw XCTSkip("macros are only supported when running tests for the host platform")
#endif
  }
}
