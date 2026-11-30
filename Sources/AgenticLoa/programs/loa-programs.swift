import Agentic
import Foundation
import Loa
import Macros
import Primitives
import Schema

public extension LoaLang.Programs {
    /// The goal a page goes to when none is named: the calling session's own, so unrelated
    /// sessions never share pages; `default` for a run nobody's session started.
    static func defaultGoal(_ context: ProgramContext) -> String {
        context.callerSessionID.map { "session-\($0)" } ?? "default"
    }

    /// Writes a page of a goal and runs the goal's program against the installed tools.
    @Program
    struct Run {
        @JSONSchema
        public struct Input: HashableSource {
            /// The goal, by title. Runs of a goal build on each other: completed reads are
            /// reused and a completed mutation is never repeated. Defaults to the calling
            /// session's own goal (`session-<id>`), or `default` when no session called.
            public let goal: String?
            /// The page to write and run. Only this page runs: earlier pages are not run
            /// again, it reads their bindings as their last runs left them. Without `source`
            /// or `edit`, the page runs as it is; without `page`, the whole goal runs.
            public let page: String?
            /// The whole page, `page <name> { … }`: for a new page or a rewrite.
            public let source: String?
            /// Changes to the current page: each `old` must occur exactly once.
            public let edit: [Edit]?
            /// The revision the edit is based on (`verify@3` or `3`). When the page has
            /// moved past it (someone else edited it), nothing is written or run and the
            /// current page comes back.
            public let base: String?

            public init(
                goal: String? = nil,
                page: String? = nil,
                source: String? = nil,
                edit: [Edit]? = nil,
                base: String? = nil
            ) {
                self.goal = goal
                self.page = page
                self.source = source
                self.edit = edit
                self.base = base
            }
        }

        @JSONSchema
        public struct Edit: HashableSource {
            public let old: String
            public let new: String

            public init(old: String, new: String) {
                self.old = old
                self.new = new
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            /// `completed`, `failed`, `suspended` (waits for the owner, or reads a call
            /// still deferred for review), `invalid` (did not parse or check; nothing ran)
            /// or `stale` (the page moved past `base`; nothing was written or run).
            /// A completed run may still hold deferred calls nobody read: see `calls`.
            public let status: String
            /// What stopped the run, with file, line and column.
            public let message: String?
            /// Checker errors and warnings, one per line.
            public let diagnostics: [String]
            /// The bindings of the pages that ran, as JSON.
            public let values: JSONValue
            /// What each call did in this run: `mail.search ran`, `mail.accounts reused`, …
            public let calls: [String]
            /// The goal's pages at the revisions this run used: `survey@2 by agent`.
            public let pages: [String]
            /// The current page, when `status` is `stale`.
            public let source: String?
        }

        public static let purpose = """
        Write a page of a goal and run it: compose the installed tools as calls in one \
        program instead of one tool call per step. A page is `page <name> { … }`; it reads \
        earlier pages' bindings (`survey.hits`) as their last runs left them, without running \
        them again. Reads already done in the goal are reused; a completed mutation is never \
        repeated.
        """

        public init() {}

        /// The catalog is what the context says the agent may invoke; the goal's pages,
        /// revisions and ledger are the host's `LoaGoals` store.
        public func run(_ input: Input, in context: ProgramContext) async throws -> Output {
            let goals = try context.capability.require(LoaGoals.self)
            let goal = try await goals.goal(titled: input.goal ?? LoaLang.Programs.defaultGoal(context), in: context.capability.workspace)

            // The page this run executes: the one written, or the one named.
            var target = input.page
            if input.source != nil || input.edit != nil {
                let current = try await goals.pages(of: goal)
                let page: LoaPageSource
                do {
                    page = try LoaPageSource(page: input.page, source: input.source, edit: input.edit, current: current)
                } catch let failure as LoaPageSource.Failure {
                    return .invalid(failure.description, pages: current)
                } catch let failure as Loa.SyntaxFailure {
                    return .invalid(failure.description, pages: current)
                }
                target = page.name
                let base: Int?
                do {
                    base = try LoaPageSource.revision(input.base, page: page.name)
                } catch let failure as LoaPageSource.Failure {
                    return .invalid(failure.description, pages: current)
                }
                if case .stale(let moved) = try await goals.write(
                    page.source,
                    page: page.name,
                    base: base,
                    author: context.metadata[LoaGoals.authorMetadataKey] ?? "agent",
                    to: goal
                ) {
                    return Output(
                        status: "stale",
                        message: "\(moved.name) is at @\(moved.revision) (by \(moved.author)), not @\(base ?? 0); nothing was written or run. Edit the current page.",
                        diagnostics: [],
                        values: .object([:]),
                        calls: [],
                        pages: current.map(\.line),
                        source: moved.source
                    )
                }
            }

            let pages = try await goals.pages(of: goal)
            if let name = target, !pages.contains(where: { $0.name == name }) {
                return .invalid("The goal '\(goal.title)' has no page '\(name)'; write it with page and source.", pages: pages)
            }
            guard !pages.isEmpty else {
                return .invalid("The goal '\(goal.title)' has no pages yet; write one with page and source.", pages: [])
            }
            let result: Loa.RunResult
            do {
                result = try await Loa.run(
                    LoaPageSource.sources(pages),
                    catalog: Loa.Catalog(capability: context.capability),
                    executor: ProgramContextExecutor(context: context),
                    ledger: try await goals.ledger(of: goal),
                    options: .init(pages: target.map { Set([$0]) })
                )
            } catch let failure as Loa.SyntaxFailure {
                return .invalid(failure.description, pages: pages)
            } catch let failure as Loa.CheckFailure {
                return Output(
                    status: "invalid",
                    message: "The program did not check; nothing ran.",
                    diagnostics: failure.diagnostics.map(\.description),
                    values: .object([:]),
                    calls: [],
                    pages: pages.map(\.line),
                    source: nil
                )
            }
            try await goals.store(result.ledger, run: result.run, pages: pages, of: goal)
            if let interruption = result.interruption {
                throw interruption
            }

            var values: [String: JSONValue] = [:]
            for (page, record) in result.pages where target.map({ $0 == page }) ?? true {
                values[page] = JSONValue(loa: .record(record))
            }
            let status = result.failure != nil ? "failed" : result.suspension != nil ? "suspended" : "completed"
            return Output(
                status: status,
                message: result.failure?.description ?? result.suspension?.description,
                diagnostics: [],
                values: .object(values),
                calls: Self.calls(result.ledger.entries(run: result.run)),
                pages: pages.map(\.line),
                source: nil
            )
        }

        /// One line per call of this run.
        static func calls(_ entries: [Loa.LedgerEntry]) -> [String] {
            entries.compactMap { entry in
                switch entry.kind {
                case .completed(let call, _): "\(call.function) ran"
                case .reused(let call, _, _): "\(call.function) reused"
                case .failed(let call, let message): "\(call.function) failed: \(message)"
                case .not_run(let call, let message): "\(call.function) did not run: \(message)"
                case .unknown(let call, let message): "\(call.function) outcome unknown: \(message)"
                case .settled(let call, let done, _, let by): "\(call.function) settled \(done ? "done" : "not done") by \(by.rawValue)"
                case .released(let call, _, let reason): "\(call.function) released\(reason.map { ": \($0)" } ?? "")"
                case .pending(let call, let message): "\(call.function) pending: \(message)"
                case .deferred(let call, let reference): "\(call.function) deferred as intent \(reference)"
                case .answered(let call, _): "\(call.function) answered"
                case .intended, .asked, .bound: nil
                }
            }
        }
    }

    /// Checks a page against its goal without writing or running anything.
    @Program
    struct Check {
        @JSONSchema
        public struct Input: HashableSource {
            /// The goal whose earlier pages the page may read. Defaults as in `Run`.
            public let goal: String?
            /// The page to check, `page <name> { … }`; it replaces the goal's page of that
            /// name for the check. Without it, the goal's pages are checked as they are.
            public let source: String?

            public init(goal: String? = nil, source: String? = nil) {
                self.goal = goal
                self.source = source
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            /// No errors: the program can run.
            public let valid: Bool
            /// Errors and warnings with file, line and column, the closest match and the
            /// signature.
            public let diagnostics: [String]
            /// Each call with an effect, in source order: `mail.send external (loop)`.
            public let effects: [String]
        }

        public static let purpose = """
        Check a page of a goal without writing or running it: names, calls and arguments \
        against the catalog, types, and the effects it would have.
        """

        public init() {}

        public func run(_ input: Input, in context: ProgramContext) async throws -> Output {
            let goals = try context.capability.require(LoaGoals.self)
            let goal = try await goals.goal(titled: input.goal ?? LoaLang.Programs.defaultGoal(context), in: context.capability.workspace)
            var pages = try await goals.pages(of: goal).map { LoaPageSource(name: $0.name, source: $0.source) }
            do {
                if let source = input.source {
                    let page = try LoaPageSource(page: nil, source: source, edit: nil, current: [])
                    if let index = pages.firstIndex(where: { $0.name == page.name }) {
                        pages[index] = page
                    } else {
                        pages.append(page)
                    }
                }
                let result = try Loa.check(
                    LoaPageSource.sources(pages),
                    catalog: Loa.Catalog(capability: context.capability)
                )
                return Output(
                    valid: result.isValid,
                    diagnostics: result.diagnostics.map(\.description),
                    effects: result.effects.filter { $0.effect != .pure }.map { effect in
                        "\(effect.function) \(effect.effect.rawValue)\(effect.inLoop ? " (loop)" : "")"
                    }
                )
            } catch let failure as Loa.SyntaxFailure {
                return Output(valid: false, diagnostics: [failure.description], effects: [])
            } catch let failure as LoaPageSource.Failure {
                return Output(valid: false, diagnostics: [failure.description], effects: [])
            }
        }
    }

    /// The catalog a Loa program may call, as signatures.
    @Program
    struct Reference {
        @JSONSchema
        public struct Input: HashableSource {
            /// These domains with full signatures; omitted, the agent's own domains in
            /// full and every other one by function names.
            public let domains: [String]?

            public init(domains: [String]? = nil) {
                self.domains = domains
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            /// One signature per line, grouped by domain, then the domains listed by name
            /// and the named types.
            public let reference: String
        }

        public static let purpose = """
        The functions a Loa program may call, one signature per line with its effect, \
        grouped by domain. Name the domains to read their signatures before calling them.
        """

        public init() {}

        public func run(_ input: Input, in context: ProgramContext) async throws -> Output {
            let catalog = Loa.Catalog(capability: context.capability)
            if let domains = input.domains, !domains.isEmpty {
                var selected = catalog
                selected.domains = catalog.domains.filter { domain in
                    domains.contains(domain.name) || domain.aliases.contains(where: domains.contains)
                }
                // Only the named types these domains use.
                return Output(reference: selected.reference(expanding: Set(selected.domains.map(\.name))))
            }
            let expanded = await Loa.Catalog.expandedDomains(in: context.capability)
            return Output(reference: catalog.reference(expanding: expanded))
        }
    }
}
