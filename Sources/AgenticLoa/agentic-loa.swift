import Agentic

/// Loa in Agentic: the model writes a Loa program instead of a series of tool calls.
/// `LoaLang.Programs.Run` runs it, calling the installed tools through the Program context (so
/// preflight, approval and recovery are the dispatcher's, unchanged), `Check`
/// checks it without running, and `Reference` gives the catalog the program
/// may call.
@Domain("loa")
public enum LoaLang {}
