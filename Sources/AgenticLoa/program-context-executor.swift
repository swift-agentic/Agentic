import Agentic
import AgenticIntents
import Loa
import Primitives
import Surface

/// Runs a Loa program's calls through a Program context: each call is the installed tool
/// `<domain>_tool_<name>`, invoked the way any Program invokes tools, so preflight,
/// approval and recovery stay the dispatcher's. Loa never calls a tool directly.
struct ProgramContextExecutor: Loa.Executor {
    let context: ProgramContext

    func call(_ call: Loa.Call) async throws -> Loa.CallOutcome {
        var input: [String: JSONValue] = [:]
        for argument in call.arguments {
            guard let label = argument.label else {
                return .not_run("\(call.qualifiedName) takes labeled arguments")
            }
            input[label] = JSONValue(loa: argument.value)
        }
        let identifier = ToolIdentifier(rawValue: "\(call.domain)_tool_\(call.function)")
        do {
            let output = try await context.invoke(
                identifier,
                input: JSONValue.object(input),
                as: JSONValue.self,
                deferrable: true
            )
            return .value(Loa.Value(json: output))
        } catch let deferral as ProgramToolDeferral {
            // Stored as an intent for review: the program goes on until it needs the value.
            return .deferred(reference: deferral.intent)
        } catch let failure as ProgramToolFailure {
            // The tool ran and reported an error: a failure value the program can handle.
            return .failure(failure.result.text ?? Self.message(failure.result.output))
        } catch ProgramContextError.toolInvocationUnavailable {
            return .not_run("this host does not run tools for programs")
        } catch ProgramContextError.toolNotAvailable {
            // Refused before anything ran: a failure value the page can handle.
            return .not_run("\(call.qualifiedName) is not available to this agent")
        } catch let error as ToolExecution.Error {
            switch error.failure.phase {
            case .decode, .preflight:
                // Never reached the tool (bad arguments, "not a git repository"): the page
                // gets a failure value it can handle.
                return .not_run(error.failure.message)
            case .call, .process, .encode:
                // The tool started and recovery could not tell what happened: a safe call
                // reads it as a failure, a guarded one is settled before the page goes on.
                return .unknown(error.failure.message)
            }
        }
        // Anything else is the host's: an approval it holds, a denial, cancellation. It
        // propagates, the call is recorded as pending, and the runtime handles it.
    }

    /// Asks the owner through the Program's user input, when the host has one.
    func ask(_ question: Loa.Question, call: Loa.Call) async throws -> Loa.Value? {
        let options = question.options ?? []
        let input: SurfaceQuestion
        if question.options != nil {
            input = .choice(
                SurfaceChoice(
                    options: options.enumerated().map { index, option in
                        SurfaceChoice.Option(id: String(index), label: option.text, value: option.text)
                    },
                    rule: question.multiple ? .many : .one
                )
            )
        } else {
            input = .text(.init())
        }
        let response: UserInputResponse
        do {
            response = try await context.ask(try UserInputRequest(prompt: question.prompt, input: input))
        } catch ProgramContextError.userInputUnavailable {
            return nil
        }
        // Skipped: leave it open for the owner.
        guard let answer = response.answer else { return nil }
        switch answer {
        case .text(let text):
            return .string(text)
        case .choice(let choice):
            let picked = choice.selected.compactMap(Int.init).filter(options.indices.contains).map { options[$0] }
            if question.multiple { return .array(picked) }
            if let first = picked.first { return first }
            return choice.custom.map(Loa.Value.string)
        case .confirmation(let flag):
            return .bool(flag)
        case .form:
            return nil
        }
    }

    /// What became of an intent: its output once executed, not run when it ended any other
    /// way, waiting while it is under review. Without an intent manager nothing can tell, so
    /// the call keeps waiting.
    func resolve(deferred reference: String, call: Loa.Call) async -> Loa.DeferredResolution {
        guard let manager = try? context.capability.require(Intents.Manager.self),
              let id = try? Intents.Intent.ID(reference),
              let intent = try? await manager.intent(id)
        else {
            return .waiting
        }
        switch intent.status {
        case .pending, .approved, .executing:
            return .waiting
        case .executed:
            return .done(Loa.Value(json: intent.execution?.output ?? .null))
        case .failed:
            return .not_run(intent.execution?.error ?? "intent \(reference) failed")
        case .denied, .cancelled, .expired:
            return .not_run("intent \(reference) was \(intent.status.rawValue)")
        }
    }

    /// A failed tool's output as one line.
    static func message(_ output: JSONValue) -> String {
        if case .object(let fields) = output {
            for key in ["message", "error", "reason"] {
                if case .string(let text)? = fields[key] { return text }
            }
        }
        if case .string(let text) = output { return text }
        return "the tool reported an error"
    }
}
