import Agentic

/// Loa in Agentic: the model writes a Loa program instead of a series of tool calls.
/// `LoaLang.Programs.Run` runs it, calling the installed tools through the Program context (so
/// preflight, approval and recovery are the dispatcher's, unchanged), `Check`
/// checks it without running, and `Reference` gives the catalog the program
/// may call.
@Domain("loa")
public enum LoaLang {}

public extension LoaLang.Programs {
    /// The programs a model calls in Loa mode: write and run, check, read the catalog.
    static var entries: [CapabilityReference] {
        [
            .program(Run.definition.identifier),
            .program(Check.definition.identifier),
            .program(Reference.definition.identifier),
        ]
    }
}

public extension LoaLang.Programs {
    /// The language and this agent's catalog, appended to its instructions in Loa mode.
    static var briefing: Instructions {
        Instructions([
            .instruction(LoaLang.Instructions.Language.definition),
            .derived(LoaLang.Instructions.catalog),
        ])
    }
}

public extension AgentCapabilityExposure {
    /// Loa mode: the provider sees only Loa's programs; every domain is reached by writing
    /// Loa. Authority is unchanged: a program reaches only the agent's available tools.
    static var loa: Self {
        .through(LoaLang.Programs.entries, instructions: LoaLang.Programs.briefing)
    }

    /// Loa's programs beside the native tools, for comparing the two on the same task.
    static var loaAlongside: Self {
        .alongside(LoaLang.Programs.entries, instructions: LoaLang.Programs.briefing)
    }
}
