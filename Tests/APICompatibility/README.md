# API compatibility checks

Checks that external clients can use Rundown's public API and that unsupported code fails compilation. CI runs these checks after the package tests for each compiler/SwiftSyntax pair.

- `CoreOnlyClient.swift` uses Rundown conditions, tags, scopes, and run entry points. Its dependency graph must exclude `Testing` and `RundownSwiftTesting`.
- `SwiftTestingClient.swift` checks concrete Swift Testing trait reuse, mixed tags, custom conformances, factory lookup, and the global/main-actor DSL and hosted entry points.
- `Negative/` contains expected compiler errors for invalid tags, incompatible callbacks, erased Testing traits, and Testing-only shorthand.

Clients are typechecked with warnings as errors, without package-level access or `@testable` imports. Runtime behavior is covered by the package tests and downstream fixtures.

## Running

Build the package, then check its modules:

```sh
swift build
python3 Tests/APICompatibility/run.py --build-path "$(swift build --show-bin-path)"
```

Use the same Xcode for both commands. `DEVELOPER_DIR` selects it; `--require-swift 6.2` verifies the actual compiler version. Swift 6 language mode on a newer compiler does not validate Swift 6.2 compatibility.

The runner accepts SwiftPM and Xcode build-product layouts, uses the selected macOS SDK and bundled Testing framework, and locates the matching macro executable beside the built modules. It typechecks the built package without rebuilding it or resolving dependencies. Compiler scratch files go into a temporary directory.
