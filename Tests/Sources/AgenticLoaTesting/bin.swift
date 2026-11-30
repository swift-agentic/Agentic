import Agentic
import AgenticLoa
import Foundation
import Loa
import Primitives
import Surface
import Readers
import Testing
import Writers

private enum AgenticLoaTestingFailure: Error {
    case failed
}

@main
struct AgenticLoaTestingMain {
    static func main() async throws {
        let reporter = PlainTextTestReporter(
            output: ClosureTestTextOutput { text in
                FileHandle.standardOutput.write(Data(text.utf8))
            }
        )
        let result = await TestRunner.run(AgenticLoaTestSuite.suite, sink: reporter)
        if result.isFailure {
            throw AgenticLoaTestingFailure.failed
        }
    }
}

/// Stands in for the governed program tool executor: records each tool call and answers
/// from a table, or fails or throws as the real one does.
actor FakeProgramTools: ProgramToolExecuting {
    enum Answer: Sendable {
        case output(JSONValue)
        case toolError(String)
        case hostError
        /// Stored as an intent, as the governed executor does for a deferrable call.
        case deferred(String)
        /// Outside the agent's available set, as the governed executor refuses it.
        case unavailable
        /// Refused by the tool's preflight: it never ran.
        case preflight(String)
    }

    struct Refusal: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Held: Error {}

    var answers: [String: Answer]
    private(set) var calls: [(tool: String, input: JSONValue)] = []

    init(_ answers: [String: Answer]) {
        self.answers = answers
    }

    nonisolated func execute<Input, Output>(
        _ identifier: ToolIdentifier,
        input: Input,
        as output: Output.Type
    ) async throws -> Output where Input: Encodable & Sendable, Output: Decodable & Sendable {
        let json = input as? JSONValue ?? .null
        let answer = await record(identifier.rawValue, json)
        switch answer {
        case .output(let value)?:
            guard let typed = value as? Output else { throw Held() }
            return typed
        case .toolError(let message)?:
            throw ProgramToolFailure(
                tool: identifier,
                result: .init(call: .init(id: "1", name: identifier.rawValue), output: .object(["message": .string(message)]), isError: true)
            )
        case .deferred(let intent)?:
            throw ProgramToolDeferral(tool: identifier, intent: intent)
        case .unavailable?:
            throw ProgramContextError.toolNotAvailable(identifier)
        case .preflight(let message)?:
            throw ToolExecution.Error(
                call: .init(id: "1", tool: identifier),
                phase: .preflight,
                underlying: Refusal(message: message)
            )
        case .hostError?, nil:
            throw Held()
        }
    }

    private func record(_ tool: String, _ input: JSONValue) -> Answer? {
        calls.append((tool, input))
        return answers[tool]
    }

    func answer(_ tool: String, with answer: Answer) {
        answers[tool] = answer
    }

    var tools: [String] { calls.map(\.tool) }
}

/// Picks the given option ids.
struct FakeUserInput: UserInputProviding {
    let selected: [String]

    func ask(_ request: UserInputRequest) async throws -> UserInputResponse {
        try UserInputResponse(answer: .choice(.init(selected: selected)), for: request)
    }
}

enum Capabilities {
    static func tool(
        _ identifier: String,
        purpose: String,
        input: JSONValue = .object(["type": "object"]),
        output: JSONValue = .object(["type": "object"]),
        risk: ActionRisk
    ) -> CapabilityInspection {
        .init(
            reference: .tool(.init(rawValue: identifier)),
            purpose: purpose,
            input: input,
            output: output,
            risk: risk
        )
    }

    static let inspections: [CapabilityInspection] = [
        tool(
            "mail_tool_search",
            purpose: "Search messages across accounts. Returns summaries.",
            input: .object([
                "type": "object",
                "properties": .object([
                    "text": .object(["type": "string"]),
                    "limit": .object(["type": "integer"]),
                    "level": .object(["type": "string", "enum": .array(["read", "draft"])]),
                    "targets": .object(["type": "array", "items": .object(["type": "string"])]),
                ]),
                "required": .array(["targets"]),
            ]),
            output: .object([
                "type": "object",
                "properties": .object([
                    "messages": .object([
                        "type": "array",
                        "items": .object([
                            "type": "object",
                            "properties": .object([
                                "subject": .object(["type": "string"]),
                                "unread": .object(["type": "boolean"]),
                            ]),
                            "required": .array(["subject", "unread"]),
                        ]),
                    ]),
                ]),
                "required": .array(["messages"]),
            ]),
            risk: .observe
        ),
        // No output schema: the result is `any`.
        tool(
            "mail_tool_send",
            purpose: "Send a message.",
            input: .object([
                "type": "object",
                "properties": .object([
                    "to": .object(["type": "array", "items": .object(["type": "string"])]),
                    "body": .object(["type": "string"]),
                ]),
                "required": .array(["to", "body"]),
            ]),
            risk: .privileged
        ),
        // Not `<domain>_tool_<name>`: left out of the catalog.
        tool("legacytool", purpose: "Old.", risk: .observe),
        // Not a tool: programs are not Loa functions.
        .init(
            reference: .program(.init(rawValue: "mail_program_digest")),
            purpose: "Digest.",
            input: .object(["type": "object"]),
            output: .object(["type": "object"])
        ),
    ]

    static let domains: [DomainDefinition] = [
        .init(namespace: .init(rawValue: "mail"), name: try? DomainName("mail"), aliases: [try! DomainName("email")]),
    ]

    static func context(goals: LoaGoals = temporaryGoals()) throws -> CapabilityContext {
        CapabilityContext(
            catalog: Catalog(domains: domains),
            inspections: inspections,
            services: try CapabilityServices().inserting(goals)
        )
    }

    static let catalog = Loa.Catalog(inspections: inspections, domains: domains)
}

/// A fresh goal store under the temporary directory.
func temporaryGoals() -> LoaGoals {
    LoaGoals(
        directory: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("agentic-loa-tests-\(UUID().uuidString)", isDirectory: true)
    )
}

/// Writes `source` as a page and runs the goal; statements outside a page become page `main`.
func runProgram(
    _ source: String,
    tools: FakeProgramTools,
    input: (any UserInputProviding)? = nil,
    goals: LoaGoals = temporaryGoals(),
    goal: String? = nil,
    base: String? = nil
) async throws -> LoaLang.Programs.Run.Output {
    let page = source.hasPrefix("page ") ? source : "page main {\n\(source)\n}"
    return try await LoaLang.Programs.Run().run(
        .init(goal: goal, source: page, base: base),
        in: ProgramContext(capability: try Capabilities.context(goals: goals), tools: tools, userInput: input)
    )
}

func runGoal(
    _ input: LoaLang.Programs.Run.Input,
    goals: LoaGoals,
    tools: FakeProgramTools = FakeProgramTools([:])
) async throws -> LoaLang.Programs.Run.Output {
    try await LoaLang.Programs.Run().run(
        input,
        in: ProgramContext(capability: try Capabilities.context(goals: goals), tools: tools)
    )
}

let searchOutput: JSONValue = .object([
    "messages": .array([.object(["subject": "Pakwerk", "unread": true])]),
])

enum AgenticLoaTestSuite {
    static let suite = TestSuite("agentic_loa", title: "Loa in Agentic") {
        Test("the catalog comes from the available tools' inspections, typed by their schemas") {
            let reference = Capabilities.catalog.reference()
            try Expect.equal(reference, """
                mail (also: email)
                  mail.search(targets: [string], level: .read | .draft?, limit: int?, text: string?) -> .{ .messages: [.{ .subject: string, .unread: bool }] } · read — Search messages across accounts.
                  mail.send(to: [string], body: string) -> any · external — Send a message.
                """, "reference")
        }

        Test("a record that recurs is named once, after the field that holds it") {
            let intent: JSONValue = .object([
                "type": "object",
                "properties": .object([
                    "id": .object(["type": "string"]),
                    "status": .object(["type": "string"]),
                    "title": .object(["type": "string"]),
                ]),
                "required": ["id", "status", "title"],
            ])
            let catalog = Loa.Catalog(inspections: [
                Capabilities.tool(
                    "intents_tool_list",
                    purpose: "List intents.",
                    output: .object([
                        "type": "object",
                        "properties": .object(["intents": .object(["type": "array", "items": intent])]),
                        "required": ["intents"],
                    ]),
                    risk: .observe
                ),
                Capabilities.tool(
                    "intents_tool_read",
                    purpose: "Read an intent.",
                    output: .object([
                        "type": "object",
                        "properties": .object(["intent": intent]),
                        "required": ["intent"],
                    ]),
                    risk: .observe
                ),
            ])
            let reference = catalog.reference()
            try Expect.equal(reference, """
                intents
                  intents.list() -> .{ .intents: [Intent] } · read — List intents.
                  intents.read() -> .{ .intent: Intent } · read — Read an intent.

                type Intent = .{ .id: string, .status: string, .title: string }
                """, "reference")
        }

        Test("a run without the host's goal store does not start") {
            var threw = false
            do {
                _ = try await LoaLang.Programs.Run().run(
                    .init(source: "page main {\n    let n = 1;\n}"),
                    in: ProgramContext(capability: CapabilityContext(inspections: Capabilities.inspections))
                )
            } catch CapabilityServices.Failure.missing_type {
                threw = true
            }
            try Expect.equal(threw, true, "LoaGoals is required")
        }

        Test("values cross as JSON: sorted object keys, cases as their name") {
            let value = Loa.Value(json: .object(["b": 1, "a": .array(["x"])]))
            try Expect.equal(value.description, #".{ .a = ["x"], .b = 1 }"#, "from JSON")
            try Expect.equal(JSONValue(loa: .case(.init("draft"))), .string("draft"), "a case")
            try Expect.equal(
                JSONValue(loa: .record(.init(nil, [.init("to", ["Client A"])]))),
                .object(["to": .array(["Client A"])]),
                "a record"
            )
        }

        Test("a run calls the installed tools by identifier and returns values and calls") {
            let tools = FakeProgramTools([
                "mail_tool_search": .output(searchOutput),
                "mail_tool_send": .output(.object(["id": "m1"])),
            ])
            let output = try await runProgram("""
                page reply {
                    let hits = mail.search(
                        targets: ["levi:*"],
                        text: "pakwerk",
                        level: .read
                    ).messages;

                    let sent = mail.send(
                        to: ["Client A"],
                        body: "Re: \\(hits.only().subject)"
                    );
                }
                """, tools: tools)
            try Expect.equal(output.status, "completed", "status: \(output.message ?? "")")
            let calls = await tools.calls
            try Expect.equal(calls.map(\.tool), ["mail_tool_search", "mail_tool_send"], "tool identifiers")
            try Expect.equal(
                calls[0].input,
                .object(["targets": .array(["levi:*"]), "text": "pakwerk", "level": "read"]),
                "labeled arguments as the tool's JSON input"
            )
            try Expect.equal(calls[1].input, .object(["to": .array(["Client A"]), "body": "Re: Pakwerk"]), "interpolated")
            try Expect.equal(output.calls, ["mail.search ran", "mail.send ran"], "calls")
            guard case .object(let pages) = output.values, case .object(let reply)? = pages["reply"] else {
                throw AgenticLoaTestingFailure.failed
            }
            try Expect.equal(reply["sent"], .object(["id": "m1"]), "values by page")
        }

        Test("a tool's error is a failure value; checker errors stop before anything runs") {
            let tools = FakeProgramTools(["mail_tool_search": .toolError("offline")])
            let handled = try await runProgram("""
                let r = mail.search(
                    targets: ["*"]
                );
                let failed = r.failed;
                let why = r.error.message;
                """, tools: tools)
            try Expect.equal(handled.status, "completed", "handled in the program")
            guard case .object(let pages) = handled.values, case .object(let top)? = pages["main"] else {
                throw AgenticLoaTestingFailure.failed
            }
            try Expect.equal(top["why"], "offline", "the tool's message")

            let invalid = try await runProgram("mail.serch(targets: []);", tools: tools)
            try Expect.equal(invalid.status, "invalid", "invalid")
            try Expect.equal(invalid.diagnostics, ["main.loa:2:1: error: mail has no function 'serch'. Did you mean 'search'?"], "diagnostics")
        }

        Test("a host error propagates; a later run of the goal reuses the read and sends once") {
            let tools = FakeProgramTools([
                "mail_tool_search": .output(searchOutput),
                "mail_tool_send": .hostError,
            ])
            let goals = temporaryGoals()
            let source = """
                let hits = mail.search(
                    targets: ["*"]
                ).messages;
                let sent = mail.send(
                    to: ["Client A"],
                    body: "about \\(hits.count) messages"
                );
                """
            var threw = false
            do {
                _ = try await runProgram(source, tools: tools, goals: goals, goal: "pakwerk")
            } catch is FakeProgramTools.Held {
                threw = true
            }
            try Expect.equal(threw, true, "the runtime gets the host's error (an approval it holds)")

            await tools.answer("mail_tool_send", with: .output(.object(["id": "m1"])))
            let second = try await runProgram(source, tools: tools, goals: goals, goal: "pakwerk")
            try Expect.equal(second.status, "completed", "completed")
            let names = await tools.tools
            try Expect.equal(names, ["mail_tool_search", "mail_tool_send", "mail_tool_send"], "search once; the held send once more")
            try Expect.equal(second.calls, ["mail.search reused", "mail.send ran"], "this run's calls")
        }

        Test("a deferred send is an intent: the run goes on, reading it waits, nothing resends") {
            let tools = FakeProgramTools([
                "mail_tool_search": .output(searchOutput),
                "mail_tool_send": .deferred("intent-7"),
            ])
            let goals = temporaryGoals()
            let unread = try await runProgram("""
                mail.send(
                    to: ["Client A"],
                    body: "Tuesday works"
                );
                let hits = mail.search(
                    targets: ["*"]
                ).messages;
                """, tools: tools, goals: goals, goal: "reply")
            try Expect.equal(unread.status, "completed", "nobody reads the send")
            try Expect.equal(unread.calls, ["mail.send deferred as intent intent-7", "mail.search ran"], "calls")

            let rerun = try await runProgram("""
                mail.send(
                    to: ["Client A"],
                    body: "Tuesday works"
                );
                let hits = mail.search(
                    targets: ["*"]
                ).messages;
                """, tools: tools, goals: goals, goal: "reply")
            let names = await tools.tools
            try Expect.equal(names, ["mail_tool_send", "mail_tool_search"], "no intent manager: still waiting, not proposed again")
            try Expect.equal(rerun.calls, ["mail.send deferred as intent intent-7", "mail.search reused"], "rerun calls")

            let reading = try await runProgram("""
                let sent = mail.send(
                    to: ["Client B"],
                    body: "Wednesday"
                );
                let id = sent.id;
                """, tools: tools)
            try Expect.equal(reading.status, "suspended", "reading a deferred value waits for review")
        }

        Test("pages are revisions: edits against a base, stale bases refused, outside edits picked up") {
            let goals = temporaryGoals()
            let first = try await runGoal(.init(goal: "g", source: "page survey {\n    let n = 1;\n}"), goals: goals)
            try Expect.equal(first.status, "completed", "status: \(first.message ?? "")")
            try Expect.equal(first.pages, ["survey@1 by agent"], "the first revision")

            let edited = try await runGoal(
                .init(goal: "g", page: "survey", edit: [.init(old: "1", new: "2")], base: "survey@1"),
                goals: goals
            )
            try Expect.equal(edited.pages, ["survey@2 by agent"], "an edit is the next revision")

            let next = try await runGoal(.init(goal: "g", source: "page use {\n    let m = survey.n + 1;\n}"), goals: goals)
            try Expect.equal(next.pages, ["survey@2 by agent", "use@1 by agent"], "pages in the order first written")
            guard case .object(let pages) = next.values, case .object(let use)? = pages["use"] else {
                throw AgenticLoaTestingFailure.failed
            }
            try Expect.equal(use["m"], 3, "a later page reads an earlier one")

            let stale = try await runGoal(
                .init(goal: "g", page: "survey", edit: [.init(old: "2", new: "5")], base: "survey@1"),
                goals: goals
            )
            try Expect.equal(stale.status, "stale", "the page moved past the base")
            try Expect.equal(stale.source, "page survey {\n    let n = 2;\n}", "the current page comes back")

            let goal = try await goals.goal(titled: "g", in: nil)
            try FileWriter(goal.sourcefile("survey")).write("page survey {\n    let n = 7;\n}", options: .overwriteWithoutBackup)
            let outside = try await runGoal(.init(goal: "g"), goals: goals)
            try Expect.equal(outside.pages, ["survey@3 by outside", "use@1 by agent"], "an outside edit is a revision")

            let shape = try await runGoal(.init(goal: "g", source: "page a {\n}\npage b {\n}"), goals: goals)
            try Expect.equal(shape.status, "invalid", "one page per file")

            let restarted = LoaGoals(directory: await goals.directory)
            let again = try await runGoal(.init(goal: "g"), goals: restarted)
            try Expect.equal(again.pages, ["survey@3 by outside", "use@1 by agent"], "the store reads the same goal")
            let runs = try await restarted.events(of: goal).filter { if case .run = $0 { true } else { false } }
            try Expect.equal(runs.count, 5, "every run is logged")
        }

        Test("a page that stops does not block the next one: only the written page runs") {
            let goals = temporaryGoals()
            let tools = FakeProgramTools([
                "mail_tool_search": .preflight("No such mailbox"),
            ])
            let broken = try await runGoal(
                .init(goal: "g", source: "page state {\n    let n = 1;\n    let r = mail.search(\n        targets: [\"*\"]\n    ).messages;\n}"),
                goals: goals,
                tools: tools
            )
            try Expect.equal(broken.status, "failed", "the first page stops: \(broken.message ?? "")")

            let next = try await runGoal(
                .init(goal: "g", source: "page find {\n    let m = state.n + 1;\n}"),
                goals: goals,
                tools: tools
            )
            try Expect.equal(next.status, "completed", "status: \(next.message ?? "")")
            try Expect.equal(next.calls, [], "the stopped page is not run again")
            guard case .object(let pages) = next.values, case .object(let find)? = pages["find"] else {
                throw AgenticLoaTestingFailure.failed
            }
            try Expect.equal(find["m"], 2, "state.n as its last run left it")
            try Expect.equal(pages["state"] == nil, true, "values of the page that ran only")
        }

        Test("the host states the author; the log has readable keys") {
            let goals = temporaryGoals()
            let written = try await LoaLang.Programs.Run().run(
                .init(goal: "a", source: "page survey {\n    let n = 1;\n}"),
                in: ProgramContext(
                    capability: try Capabilities.context(goals: goals),
                    tools: FakeProgramTools([:]),
                    metadata: [LoaGoals.authorMetadataKey: "levi"]
                )
            )
            try Expect.equal(written.pages, ["survey@1 by levi"], "the person the host names")
            let goal = try await goals.goal(titled: "a", in: nil)
            let log = try TextFileReader(goal.logfile).read().text
            try Expect.equal(log.contains(#""kind":"revision""#), true, "a revision line: \(log)")
            try Expect.equal(log.contains(#""kind":"run""#), true, "a run line")
            try Expect.equal(log.contains("_0"), false, "no positional keys")
        }

        Test("a tool the agent may not use is a failure value; nothing ran") {
            let output = try await runProgram("""
                let r = mail.search(
                    targets: ["*"]
                );
                let why = r.error.message;
                """, tools: FakeProgramTools(["mail_tool_search": .unavailable]))
            try Expect.equal(output.status, "completed", "handled in the page")
            try Expect.equal(output.calls, ["mail.search did not run: mail.search is not available to this agent"], "calls")
        }

        Test("a preflight refusal is a failure value; the page goes on") {
            let output = try await runProgram("""
                let r = mail.search(
                    targets: ["*"]
                );
                let why = r.error.message;
                """, tools: FakeProgramTools(["mail_tool_search": .preflight("No such mailbox")]))
            try Expect.equal(output.status, "completed", "handled in the page")
            try Expect.equal(output.calls, ["mail.search did not run: No such mailbox"], "calls")
        }

        Test("ask goes to the Program's user input") {
            let output = try await runProgram("""
                let pick = ask(
                    "Which account?",
                    options: ["levi", "team"]
                );
                """, tools: FakeProgramTools([:]), input: FakeUserInput(selected: ["1"]))
            try Expect.equal(output.status, "completed", "answered by the host")
            guard case .object(let pages) = output.values, case .object(let top)? = pages["main"] else {
                throw AgenticLoaTestingFailure.failed
            }
            try Expect.equal(top["pick"], "team", "the chosen option")

            let waiting = try await runProgram("let pick = ask(\"Which account?\");", tools: FakeProgramTools([:]))
            try Expect.equal(waiting.status, "suspended", "no user input: the run waits")
        }

        Test("check and reference programs") {
            let context = ProgramContext(capability: try Capabilities.context())
            let check = try await LoaLang.Programs.Check().run(
                .init(source: "page check {\nfor x in [1, 2] {\n    mail.send(\n        to: [\"a\"],\n        body: \"same\"\n    );\n}\n}"),
                in: context
            )
            try Expect.equal(check.valid, true, "valid")
            try Expect.equal(check.effects, ["mail.send external (loop)"], "effects")
            try Expect.equal(check.diagnostics.count, 1, "the loop warning")

            let reference = try await LoaLang.Programs.Reference().run(
                .init(domains: ["email"]),
                in: context
            )
            try Expect.equal(reference.reference.hasPrefix("mail (also: email)"), true, "by alias")
        }
    }
}

// Literals for test JSON only.
extension JSONValue: @retroactive ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self = .string(value)
    }
}

extension JSONValue: @retroactive ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) {
        self = .int(value)
    }
}

extension JSONValue: @retroactive ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }
}

extension JSONValue: @retroactive ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: JSONValue...) {
        self = .array(elements)
    }
}
