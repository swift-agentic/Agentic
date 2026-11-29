import Foundation

/// A program's tool call the host stored for review (an intent) instead of running it.
/// Thrown only to a caller that invoked with `deferrable: true`: it can go on without the
/// result and ask about `intent` later. Every other caller is suspended as for a pending
/// approval, so a deferral never lets a call skip review.
public struct ProgramToolDeferral:
    Error,
    Sendable,
    Hashable,
    LocalizedError
{
    public let tool: ToolIdentifier
    /// The intent's identifier.
    public let intent: String

    public init(
        tool: ToolIdentifier,
        intent: String
    ) {
        self.tool = tool
        self.intent = intent
    }

    public var errorDescription: String? {
        "Program tool '\(tool.rawValue)' was stored as intent \(intent) for review; it has not run."
    }
}
