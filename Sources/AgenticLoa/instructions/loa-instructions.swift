import Agentic
import Loa

/// What a model in Loa mode needs: the language, and the catalog of functions it may call,
/// rendered for its own capabilities.
public extension LoaLang.Instructions {
    @Instruction
    enum Language: Instruction {
        /// The programs by the names the model calls them.
        static let run = CapabilityReference.program(LoaLang.Programs.Run.definition.identifier).providerName
        static let check = CapabilityReference.program(LoaLang.Programs.Check.definition.identifier).providerName
        static let reference = CapabilityReference.program(LoaLang.Programs.Reference.definition.identifier).providerName

        public static let content = """
        LOA

        You act by writing Loa programs, not by calling tools one at a time. A goal is a
        program of pages; each page is `page <name> { … }` with statements inside. Write or
        change one page with `\(run)` (page, and source for a new page, or edit with
        old/new pairs against base `<page>@<revision>`). It checks the goal and runs that
        page only: earlier pages are not run again, their bindings are what their last runs
        left. Without a goal, pages go to this conversation's own goal; name one to start
        separate work. `\(check)` checks a page without running; `\(reference)` gives the
        signatures of the domains you name.

        let hits = mail.search(
            targets: ["*"],
            text: "invoice"
        ).messages;

        let unread = hits.where(.unread);

        for message in unread {
            let sent = mail.send(
                to: [message.from],
                body: "Thanks: \\(message.subject)"
            );
        }

        let pick = ask(
            "Which account?",
            options: ["levi", "team"]
        );

        - Calls are `domain.function(label: value)`; results are typed records.
        - Later pages read earlier pages' bindings: `survey.hits`.
        - Reads already done in the goal are reused; a completed mutation is never sent
          again. To repeat one on purpose, write `again domain.function(…)`; the owner
          decides.
        - A call that fails is a value: check `r.failed` and `r.error.message`, or let it
          stop the page by using it. A call held for review is `r.deferred`; the page goes on
          until something reads it.
        - `ask(…)` asks the owner and waits for the answer.
        - Every call still goes through the owner's approval rules.
        """
    }

    /// The catalog: the functions this agent's programs may call, with signatures.
    static let catalog = InstructionIdentifier(rawValue: "loa.instructions.catalog")

    /// Renders the catalog from the reading agent's own capabilities, so a delegate gets
    /// its own, not its parent's.
    struct CatalogDeriver: InstructionDeriving {
        public init() {}

        public var identifier: InstructionIdentifier {
            LoaLang.Instructions.catalog
        }

        /// Full signatures for the domains of the agent's visible tools, one line of names
        /// for every other available domain (expanded with `loa_program_reference`). Without
        /// the agent's capability state, every domain is written out.
        public func instruction(in context: CapabilityContext) async throws -> InstructionDefinition? {
            let expanded = await Loa.Catalog.expandedDomains(in: context)
            let reference = Loa.Catalog(capability: context).reference(expanding: expanded)
            guard !reference.isEmpty else { return nil }
            return InstructionDefinition(
                identifier: identifier,
                content: """
                LOA CATALOG

                The functions your programs may call. Domains listed by name only: read their \
                signatures with `loa_program_reference` (domains: [...]) before calling them.

                """ + reference
            )
        }
    }
}

public extension LoaLang {
    static var instructionDerivers: [any InstructionDeriving] {
        [LoaLang.Instructions.CatalogDeriver()]
    }
}
