import Rundown
import Testing

// Swift Testing's public evaluate() method supplies the asynchronous witness.
extension Testing.ConditionTrait: Rundown.AsyncConditionTrait, Rundown.MetadataTrait {
  public var traitMetadata: Rundown.TraitMetadata {
    // Swift Testing 6.2 exposes the public source path as _filePath; 6.3 renamed it.
#if compiler(>=6.3)
    let filePath = sourceLocation.filePath
#else
    let filePath = sourceLocation._filePath
#endif

    return .init(comments: comments.map(\.rawValue),
                 sourceLocation: .init(fileID: sourceLocation.fileID, filePath: filePath,
                                       line: sourceLocation.line, column: sourceLocation.column))
  }
}
