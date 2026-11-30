/// Renders an instruction from the capabilities of the agent that reads it, such as the
/// catalog of functions a Loa program may call. A domain installs it
/// (`Domain.instructionDerivers`); an agent's instructions name it with
/// `Instructions.Part.derived(identifier)`, and each agent that reads it, a delegate
/// included, gets it rendered for its own capabilities when its session starts.
public protocol InstructionDeriving: Sendable {
    var identifier: InstructionIdentifier { get }

    /// The instruction for this context; nil when there is nothing to say.
    func instruction(in context: CapabilityContext) async throws -> InstructionDefinition?
}
