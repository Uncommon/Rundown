import os
import Rundown
import Testing

struct SwiftTestingReporter: Reporter {
  // Async task groups inherit Swift Testing's context. The sync traversal's
  // GCD workers do not, so sync callers pass false.
  let allowsConcurrency: Bool
  private let cancelsTaskOnSkip: Bool
  private let receivedCancellation = OSAllocatedUnfairLock(initialState: false)

  init(allowsConcurrency: Bool, cancelsTaskOnSkip: Bool = false) {
    self.allowsConcurrency = allowsConcurrency
    self.cancelsTaskOnSkip = cancelsTaskOnSkip
  }

  var shouldStop: Bool {
    Task.isCancelled || receivedCancellation.withLock { $0 }
  }

  func scope(for node: ExampleNode, _ body: () async -> Void) async {
    await body()
  }

  func scope(for node: ExampleNode, _ body: () -> Void) {
    body()
  }

  func classify(_ error: any Error) -> ErrorKind {
    switch error {
      case is ExpectationFailedError:
        return .alreadyReported
      case is CancellationError where Task.isCancelled:
        return .skip
      // Test.cancel throws a type that the toolchain's Testing module does not
      // expose. Match its qualified name to avoid catching unrelated errors.
      case _ where String(reflecting: type(of: error)) == "Testing.SkipInfo":
        return .skip
      default:
        return .failure
    }
  }

  func classifyConditionError(_ error: any Error) -> ErrorKind {
    // Swift Testing skips represent host cancellation, including Test.cancel
    // before a parameterized function has entered any individual case.
    classify(error)
  }

  func report(_ error: any Error, kind: ErrorKind, at node: ExampleNode,
              sourceLocation: DeclarationLocation?) -> ErrorHandlingDecision {
    switch kind {
      case .skip:
        // A child can observe cancellation before the rest of the run does.
        receivedCancellation.withLock { $0 = true }
        if cancelsTaskOnSkip && !Task.isCancelled {
          // Test.cancel throws in a parameterized function scope, where there
          // is no current case to cancel. Root teardown still needs cancellation.
          withUnsafeCurrentTask { $0?.cancel() }
        }
        return .handled
      case .alreadyReported:
        return .handled
      case .failure:
        break
    }

    var path = ExampleRunner.current?.path ?? []
    // An around hook wraps its child outside its own node scope.
    if path.isEmpty || node.isAroundHook {
      path.append(node.description)
    }
    let comment = Comment(rawValue: path.joined(separator: ", "))
    if let location = sourceLocation {
      Issue.record(error, comment,
                   sourceLocation: SourceLocation(fileID: location.fileID,
                                                  filePath: location.filePath,
                                                  line: location.line,
                                                  column: location.column))
    }
    else {
      Issue.record(error, comment)
    }
    return .handled
  }
}
