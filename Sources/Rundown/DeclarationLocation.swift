/// The declaration of an executable DSL element, independent of a test host.
/// Capture the components as default arguments at the public DSL boundary;
/// a default constructed here would point into Rundown instead of the caller.
public struct DeclarationLocation: Sendable, Equatable {
  public let fileID: String
  public let filePath: String
  public let line: Int
  public let column: Int

  public init(fileID: String, filePath: String, line: Int, column: Int) {
    self.fileID = fileID
    self.filePath = filePath
    self.line = line
    self.column = column
  }
}
