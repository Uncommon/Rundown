# Rundown

Rundown organizes Swift tests by behavior, with named groups, examples, shared hooks, and fixtures. It works with Swift Testing and XCTest using their existing assertions.

```swift
try spec("Cart") {
  context("with two items") {
    it("adds the prices") {
      #expect([19, 23].reduce(0, +) == 42)
    }
  }
}
```

Version 0.1.0 is an initial preview; the public API may change before 1.0.

## Installation

Requires Swift 6.2+ and Xcode 26+. Supported deployment targets are macOS 15, iOS 17, tvOS 17, watchOS 10, and Mac Catalyst 17 or later.

Add the package in Xcode or in `Package.swift`:

```swift
.package(url: "https://github.com/Uncommon/Rundown.git",
         .upToNextMinor(from: "0.1.0"))
```

Add the corresponding product to your test target:

| Test framework | Product |
| --- | --- |
| Swift Testing | `RundownSwiftTesting` |
| XCTest | `Rundown` |

## Guides

- [Rundown elements](Documentation/Elements.md): examples, groups, hooks, fixtures, and traits.
- [Swift Testing integration](Documentation/SwiftTesting.md): suites, reporting, trait reuse, and experimental discovery.
- [XCTest integration](Documentation/XCTest.md): test cases, activities, and reporting.
