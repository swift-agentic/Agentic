import Agentic

/// The code map: declarations, references and calls of the current Swift package,
/// resolved without a compiler by Blueprint. Every edge carries its basis.
@Domain("code", aliases: ["blueprint"])
public enum Code {}
