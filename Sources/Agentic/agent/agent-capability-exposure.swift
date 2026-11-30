/// How an agent's capabilities reach the provider. Authority is the same in every route:
/// the agent's `available` set and the approval policy decide what it may do; exposure only
/// decides whether the model calls capabilities natively or through entry points.
///
/// ```swift
/// AgentCapabilities(available: …, visible: …, exposure: .loa)   // AgenticLoa
/// ```
public struct AgentCapabilityExposure:
    Sendable,
    Codable,
    Hashable
{
    public enum Route: String, Sendable, Codable, Hashable, CaseIterable {
        /// The visible set is declared, the rest of `available` callable by name.
        case native
        /// Only `entries` are declared and callable; everything else is reached through
        /// them (a Loa program calls the agent's tools). Nothing is exposed twice.
        case through
        /// `entries` are declared beside the native projection: both ways at once, for
        /// comparing the two on the same task.
        case alongside
    }

    public let route: Route
    /// The entry points: capabilities the model calls to reach the rest. They become
    /// available to the agent; they reach only what the agent may reach (a program's tool
    /// calls are scoped to the agent's `available` set).
    public let entries: [CapabilityReference]
    /// What the model needs to use the entry points (a language, a catalog), appended to
    /// the agent's instructions; derived parts are rendered for the agent.
    public let instructions: Instructions

    public init(
        route: Route,
        entries: [CapabilityReference] = [],
        instructions: Instructions = Instructions([])
    ) {
        self.route = route
        self.entries = route == .native ? [] : entries
        self.instructions = route == .native ? Instructions([]) : instructions
    }

    public static let native = Self(route: .native)

    public static func through(
        _ entries: [CapabilityReference],
        instructions: Instructions = Instructions([])
    ) -> Self {
        .init(route: .through, entries: entries, instructions: instructions)
    }

    public static func alongside(
        _ entries: [CapabilityReference],
        instructions: Instructions = Instructions([])
    ) -> Self {
        .init(route: .alongside, entries: entries, instructions: instructions)
    }

    /// The entries as a capability set, to add to `available` and `visible`.
    public var entrySet: AgentCapabilitySet {
        AgentCapabilitySet(
            tools: entries.compactMap { if case .tool(let id) = $0 { id } else { nil } },
            programs: entries.compactMap { if case .program(let id) = $0 { id } else { nil } },
            inferences: entries.compactMap { if case .inference(let id) = $0 { id } else { nil } },
            agents: entries.compactMap { if case .agent(let id) = $0 { id } else { nil } }
        )
    }
}
