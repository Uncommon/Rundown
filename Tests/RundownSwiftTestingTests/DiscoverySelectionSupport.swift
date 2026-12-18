#if canImport(Darwin) && compiler(>=6.4)
@testable import Rundown
@testable import RundownSwiftTesting

extension DiscoveryCase {
  func runSelected(from selection: ExampleNode) async throws {
    guard let root = selecting(from: selection)
    else { return }
    try await root.run(with: PlainReporter(), conditionsResolved: true)
  }
}
#endif
