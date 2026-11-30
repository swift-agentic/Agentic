public enum ProgramContextError:
    Error,
    Sendable,
    Equatable
{
    case inferenceUnavailable
    case toolInvocationUnavailable
    case programInvocationUnavailable
    case userInputUnavailable
    case artifactStorageUnavailable
    /// The tool is not in the calling agent's available capabilities: a program reaches
    /// exactly what its agent may reach, nothing installed beyond it.
    case toolNotAvailable(ToolIdentifier)
}

public protocol ProgramInferenceExecuting: Sendable {
    func infer<
        ProgramType: Program,
        InferenceType: Inference
    >(
        _ site: InferenceSite<
            ProgramType,
            InferenceType
        >,
        input: InferenceType.Input
    ) async throws -> InferenceType.Output
}

public protocol ProgramToolExecuting: Sendable {
    func execute<Input, Output>(
        _ identifier: ToolIdentifier,
        input: Input,
        as output: Output.Type
    ) async throws -> Output
    where
        Input: Encodable & Sendable,
        Output: Decodable & Sendable

    /// With `deferrable`, a call the approval handler defers may be stored as an intent
    /// and thrown back as `ProgramToolDeferral`; without it, a deferral suspends.
    func execute<Input, Output>(
        _ identifier: ToolIdentifier,
        input: Input,
        as output: Output.Type,
        deferrable: Bool
    ) async throws -> Output
    where
        Input: Encodable & Sendable,
        Output: Decodable & Sendable
}

public extension ProgramToolExecuting {
    /// Executors that cannot store intents treat every call as not deferrable.
    func execute<Input, Output>(
        _ identifier: ToolIdentifier,
        input: Input,
        as output: Output.Type,
        deferrable _: Bool
    ) async throws -> Output
    where
        Input: Encodable & Sendable,
        Output: Decodable & Sendable
    {
        try await execute(identifier, input: input, as: output)
    }
}

public protocol ProgramExecuting: Sendable {
    func execute<ProgramType: Program>(
        _ program: ProgramType.Type,
        input: ProgramType.Input,
        in context: ProgramContext
    ) async throws -> ProgramType.Output
}

public protocol UserInputProviding: Sendable {
    func ask(
        _ request: UserInputRequest
    ) async throws -> UserInputResponse
}

public struct ProgramContext: Sendable {
    /// The same context a Tool receives: workspace, catalog, the available capabilities'
    /// inspections and the host's services.
    public let capability: CapabilityContext

    private let inference: (any ProgramInferenceExecuting)?
    private let tools: (any ProgramToolExecuting)?
    private let programs: (any ProgramExecuting)?
    private let userInput: (any UserInputProviding)?
    private let artifactStore: (any AgentArtifactStore)?

    public let metadata: [String: String]

    public init(
        capability: CapabilityContext = .init(),
        inference: (any ProgramInferenceExecuting)? = nil,
        tools: (any ProgramToolExecuting)? = nil,
        programs: (any ProgramExecuting)? = nil,
        userInput: (any UserInputProviding)? = nil,
        artifacts: (any AgentArtifactStore)? = nil,
        metadata: [String: String] = [:]
    ) {
        self.capability = capability
        self.inference = inference
        self.tools = tools
        self.programs = programs
        self.userInput = userInput
        self.artifactStore = artifacts
        self.metadata = metadata
    }

    public func infer<
        ProgramType: Program,
        InferenceType: Inference
    >(
        _ site: InferenceSite<
            ProgramType,
            InferenceType
        >,
        input: InferenceType.Input
    ) async throws -> InferenceType.Output {
        guard let inference else {
            throw ProgramContextError.inferenceUnavailable
        }

        return try await inference.infer(
            site,
            input: input
        )
    }

    /// Invokes a tool through the host's governed path. `deferrable` says this program can
    /// go on without the result: a call the host defers for review then throws
    /// `ProgramToolDeferral` instead of suspending the program.
    public func invoke<Input, Output>(
        _ identifier: ToolIdentifier,
        input: Input,
        as output: Output.Type,
        deferrable: Bool = false
    ) async throws -> Output
    where
        Input: Encodable & Sendable,
        Output: Decodable & Sendable
    {
        guard let tools else {
            throw ProgramContextError.toolInvocationUnavailable
        }

        return try await tools.execute(
            identifier,
            input: input,
            as: output,
            deferrable: deferrable
        )
    }

    public func ask(
        _ request: UserInputRequest
    ) async throws -> UserInputResponse {
        guard let userInput else {
            throw ProgramContextError.userInputUnavailable
        }

        return try await userInput.ask(
            request
        )
    }

    public func run<ProgramType: Program>(
        _ program: ProgramType.Type,
        input: ProgramType.Input
    ) async throws -> ProgramType.Output {
        guard let programs else {
            throw ProgramContextError.programInvocationUnavailable
        }

        return try await programs.execute(
            program,
            input: input,
            in: self
        )
    }

    public func requireArtifactStore() throws -> any AgentArtifactStore {
        guard let artifactStore else {
            throw ProgramContextError.artifactStorageUnavailable
        }

        return artifactStore
    }
}

public extension ProgramContext {
    /// Metadata key for the agent session that called the program, set by the runtime when
    /// a model invokes it; absent when the host or a person runs it.
    static let callerSessionMetadataKey = "caller_session"

    /// The agent session that called this program, when a model did.
    var callerSessionID: String? {
        metadata[Self.callerSessionMetadataKey]
    }
}
