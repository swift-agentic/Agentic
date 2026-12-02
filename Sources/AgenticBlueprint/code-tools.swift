import Agentic
import Blueprint
import BlueprintText
import BlueprintViews
import Foundation
import Macros
import Reporting
import Schema

public extension Code {
    @JSONSchema
    struct SymbolReference: Sendable, Codable, Hashable {
        public let key: String
        public let display: String
        public let kind: String
        public let path: String
        public let line: Int

        public init(_ summary: Blueprint.SymbolSummary) {
            self.key = summary.key
            self.display = summary.display
            self.kind = summary.requirement ? "requirement" : summary.kind
            self.path = summary.path
            self.line = summary.line
        }
    }

    @JSONSchema
    enum Direction: String, Codable, Sendable, Hashable, CaseIterable {
        case incoming
        case outgoing
    }

    @JSONSchema
    struct EdgeRow: Sendable, Codable, Hashable {
        public let depth: Int
        public let relation: String
        /// The neighbour's key; nil for file-level code and for unresolved edges.
        public let key: String?
        public let display: String?
        public let basis: String
        /// The weakest basis on the path from the focus: a row two hops out
        /// is only as certain as its weakest hop.
        public let certainty: String
        public let via: String?
        public let path: String
        public let line: Int
    }
}

public extension Code {
    /// A symbol in a neighbourhood graph.
    @JSONSchema
    struct GraphNode: Sendable, Codable, Hashable {
        public let key: String
        public let display: String
        public let kind: String
        public let path: String
        public let line: Int
    }

    /// A certain edge, user → used (caller → callee).
    @JSONSchema
    struct GraphEdge: Sendable, Codable, Hashable {
        public let source: String
        public let destination: String
        public let relation: String
        public let basis: String
        /// The requirement a dispatch call goes through.
        public let via: String?
        public let path: String
        public let line: Int
    }

    /// The certain edges around a symbol, as a graph for views.
    @JSONSchema
    struct Neighbourhood: Sendable, Codable, Hashable {
        public let focus: String
        public let incoming: Bool
        public let nodes: [Code.GraphNode]
        public let edges: [Code.GraphEdge]
        /// Candidate and unresolved edges, not drawn.
        public let uncertain: Int
        public let truncated: Bool
        /// The package root, so the conversation can open an explorer here.
        public let root: String

        init(_ view: BlueprintViews.NeighbourhoodView, root: String) {
            self.root = root
            self.focus = view.focus
            self.incoming = view.incoming
            self.nodes = view.nodes.map { GraphNode(key: $0.key, display: $0.display, kind: $0.kind, path: $0.path, line: $0.line) }
            self.edges = view.edges.map {
                GraphEdge(source: $0.source, destination: $0.destination, relation: $0.relation, basis: $0.basis,
                          via: $0.via, path: $0.path, line: $0.line)
            }
            self.uncertain = view.uncertain
            self.truncated = view.truncated
        }

        var view: BlueprintViews.NeighbourhoodView {
            BlueprintViews.NeighbourhoodView(
                focus: focus,
                incoming: incoming,
                nodes: nodes.map { .init(key: $0.key, display: $0.display, kind: $0.kind, path: $0.path, line: $0.line) },
                edges: edges.map {
                    .init(source: $0.source, destination: $0.destination, relation: $0.relation, basis: $0.basis,
                          via: $0.via, path: $0.path, line: $0.line)
                },
                uncertain: uncertain,
                truncated: truncated,
                root: root
            )
        }
    }

    /// A symbol in the code report, with its count (users, uncertain edges).
    @JSONSchema
    struct ReportRow: Sendable, Codable, Hashable {
        public let key: String
        public let display: String
        public let path: String
        public let line: Int
        public let count: Int
    }

    /// Certain edges from one module into another.
    @JSONSchema
    struct Crossing: Sendable, Codable, Hashable {
        public let from: String
        public let to: String
        public let edges: Int
    }

    /// Where text matched: the material it is in.
    @JSONSchema
    enum Material: String, Codable, Sendable, Hashable, CaseIterable {
        case literal
        case comment
        case code
    }

    /// One place holding matches: a symbol (key set) or a file.
    @JSONSchema
    struct ContentPlace: Sendable, Codable, Hashable {
        /// Nil at file level.
        public let key: String?
        public let display: String
        public let path: String
        public let line: Int
        /// Every match in it, listed or not.
        public let count: Int
    }

    /// One declaration of an outline, for views.
    @JSONSchema
    struct OutlineRow: Sendable, Codable, Hashable {
        public let depth: Int
        public let name: String
        public let kind: String
        public let key: String?
        public let line: Int
        public let detail: String?
        public let references: Int
    }
}

public extension Code.Tools {
    @Tool("find")
    struct Find: Tool {
        @JSONSchema
        public struct Input: HashableSource {
            /// A name (`place`), qualified name (`Shelving.place`), labels (`place(_:at:)`),
            /// a key (`swift:Module/…`) or a quoted literal (`"stock_audit"`).
            public let query: String
            /// Directory inside the workspace whose package is mapped; default: the workspace.
            public let path: String?
            public let limit: Int?

            public init(query: String, path: String? = nil, limit: Int? = nil) {
                self.query = query
                self.path = path
                self.limit = limit
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let query: String
            /// exact, literal, similar or none.
            public let match: String
            public let total: Int
            public let symbols: [Code.SymbolReference]
            public let text: String
        }

        public static let purpose =
            "Find declarations in the current Swift package by name, qualified name, labels, key or quoted literal. Returns keys to pass to \(Code.Tools.Expand.definition.identifier.rawValue)."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let root = try Code.packageRoot(path: input.path, in: context)
            let index = try await context.require(Code.Runtime.self).index(root: root)
            let result = index.find(input.query, limit: min(max(input.limit ?? 20, 1), 100))
            return Output(
                query: result.query,
                match: result.match,
                total: result.total,
                symbols: result.symbols.map(Code.SymbolReference.init),
                text: BlueprintText.find(result)
            )
        }

        public func render(_ output: Output, input _: Input) -> String? {
            output.text
        }
    }

    @Tool("outline")
    struct Outline: Tool {
        @JSONSchema
        public struct Input: HashableSource {
            /// Source file, relative to the package root.
            public let file: String
            public let path: String?

            public init(file: String, path: String? = nil) {
                self.file = file
                self.path = path
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let path: String
            public let module: String
            public let declarations: Int
            /// Edge counts by basis: `lexical 12`, `unresolved 3`.
            public let edges: [String]
            /// The declarations in source order, nested by depth.
            public let rows: [Code.OutlineRow]
            public let text: String
        }

        public static let purpose =
            "Outline one Swift file: its declarations with nesting, and under each the references and calls it makes, where they resolve and on what basis."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let root = try Code.packageRoot(path: input.path, in: context)
            let index = try await context.require(Code.Runtime.self).index(root: root)
            guard let outline = index.outline(path: input.file) else {
                throw Code.Failure.no_such_file(input.file)
            }
            return Output(
                path: outline.path,
                module: outline.module,
                declarations: outline.entries.count,
                edges: outline.bases.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" },
                rows: BlueprintViews.OutlineView(outline).rows.map {
                    Code.OutlineRow(depth: $0.depth, name: $0.name, kind: $0.kind, key: $0.key, line: $0.line,
                                    detail: $0.detail, references: $0.references)
                },
                text: BlueprintText.outline(outline)
            )
        }

        /// The file's declarations as a table, beside the text the model reads.
        public func present(_ output: Output, input _: Input, preflight _: ToolPreflight?) -> ToolPresentation? {
            let view = BlueprintViews.OutlineView(
                path: output.path,
                module: output.module,
                bases: [:],
                rows: output.rows.map {
                    .init(depth: $0.depth, name: $0.name, kind: $0.kind, key: $0.key, line: $0.line,
                          detail: $0.detail, references: $0.references)
                }
            )
            return (try? BlueprintViews.outline(view)).map { ToolPresentation($0, placement: .inspector) }
        }

        public func render(_ output: Output, input _: Input) -> String? {
            output.text
        }
    }

    @Tool("expand")
    struct Expand: Tool {
        @JSONSchema
        public struct Input: HashableSource {
            /// A key from the code find tool, or a name that names one symbol.
            public let symbol: String
            public let direction: Code.Direction?
            /// Rings to walk; default 1, at most 4.
            public let depth: Int?
            public let page: Int?
            public let page_size: Int?
            /// Count calls to a protocol requirement as callers of its implementations; default true.
            public let dispatch: Bool?
            /// Include candidates and unresolved edges; default true.
            public let unresolved: Bool?
            public let path: String?

            public init(
                symbol: String,
                direction: Code.Direction? = nil,
                depth: Int? = nil,
                page: Int? = nil,
                page_size: Int? = nil,
                dispatch: Bool? = nil,
                unresolved: Bool? = nil,
                path: String? = nil
            ) {
                self.symbol = symbol
                self.direction = direction
                self.depth = depth
                self.page = page
                self.page_size = page_size
                self.dispatch = dispatch
                self.unresolved = unresolved
                self.path = path
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let focus: Code.SymbolReference
            public let total: Int
            public let page: Int
            public let pages: Int
            public let rows: [Code.EdgeRow]
            public let frontier: [String]
            /// The certain edges around the symbol, for the graph view.
            public let neighbourhood: Code.Neighbourhood
            public let text: String
        }

        public static let purpose =
            "Walk the edges around one symbol (callers, references, implementations; or what it calls), page by page, with a frontier of what lies beyond. Each edge shows its basis: lexical, qualified and labels are resolved; dispatch is a protocol call; candidates and unresolved need review."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let root = try Code.packageRoot(path: input.path, in: context)
            let index = try await context.require(Code.Runtime.self).index(root: root)
            let id = try Code.symbol(input.symbol, in: index)
            let page = index.expand(
                Blueprint.ExpandRequest(
                    symbol: id,
                    direction: input.direction == .outgoing ? .outgoing : .incoming,
                    depth: min(max(input.depth ?? 1, 1), 4),
                    page: max(input.page ?? 1, 1),
                    pageSize: min(max(input.page_size ?? 20, 1), 100),
                    dispatch: input.dispatch ?? true,
                    uncertain: input.unresolved ?? true
                )
            )
            return Output(
                focus: Code.SymbolReference(page.focus),
                total: page.total,
                page: page.page,
                pages: page.pages,
                rows: page.rows.map { row in
                    Code.EdgeRow(
                        depth: row.depth,
                        relation: row.relation,
                        key: row.symbol?.key,
                        display: row.symbol?.display,
                        basis: row.basis,
                        certainty: row.pathBasis,
                        via: row.via,
                        path: row.site.path,
                        line: row.site.line
                    )
                },
                frontier: page.frontier.map(\.symbol.key),
                neighbourhood: Code.Neighbourhood(
                    BlueprintViews.NeighbourhoodView(
                        index.neighbourhood(
                            Blueprint.NeighbourhoodRequest(
                                symbol: id,
                                direction: input.direction == .outgoing ? .outgoing : .incoming,
                                depth: min(max(input.depth ?? 1, 1), 4),
                                dispatch: input.dispatch ?? true
                            )
                        )
                    ),
                    root: index.root
                ),
                text: BlueprintText.page(page)
            )
        }

        /// The neighbourhood as a graph and an edge table, under the answer.
        public func present(_ output: Output, input _: Input, preflight _: ToolPreflight?) -> ToolPresentation? {
            (try? BlueprintViews.neighbourhood(output.neighbourhood.view)).map { ToolPresentation($0) }
        }

        public func render(_ output: Output, input: Input) -> String? {
            guard output.page < output.pages else {
                return output.text
            }
            return output.text
                + "\n[\(Self.definition.identifier.rawValue) {\"symbol\": \"\(output.focus.key)\", \"page\": \(output.page + 1)} continues.]"
        }
    }

    @Tool("report")
    struct Report: Tool {
        @JSONSchema
        public struct Input: HashableSource {
            /// Rows per section; default 15.
            public let limit: Int?
            public let path: String?

            public init(limit: Int? = nil, path: String? = nil) {
                self.limit = limit
                self.path = path
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let symbols: Int
            /// Most-used symbols: count = distinct symbols using them through certain edges.
            public let hubs: [Code.ReportRow]
            public let crossings: [Code.Crossing]
            /// Reached only by candidate or unresolved edges: check before renaming.
            public let uncertain_only: [Code.ReportRow]
            /// Not public, not an override, requirement or witness, and nothing refers to them: check before deleting.
            public let unreferenced: [Code.ReportRow]
            public let unreferenced_total: Int
            public let text: String
        }

        public static let purpose =
            "What matters in a package or monorepo: most-used symbols, edges between modules, symbols only uncertain edges reach, and declarations nothing refers to."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let root = try Code.packageRoot(path: input.path, in: context)
            let index = try await context.require(Code.Runtime.self).index(root: root)
            let report = index.report(limit: min(max(input.limit ?? 15, 1), 100))
            let view = BlueprintViews.ReportView(report)
            func rows(_ items: [BlueprintViews.ReportRow]) -> [Code.ReportRow] {
                items.map { Code.ReportRow(key: $0.key, display: $0.display, path: $0.path, line: $0.line, count: $0.count) }
            }
            return Output(
                symbols: view.symbols,
                hubs: rows(view.hubs),
                crossings: view.crossings.map { Code.Crossing(from: $0.from, to: $0.to, edges: $0.edges) },
                uncertain_only: rows(view.uncertainOnly),
                unreferenced: rows(view.unreferenced),
                unreferenced_total: view.unreferencedTotal,
                text: BlueprintText.report(report)
            )
        }

        public func render(_ output: Output, input _: Input) -> String? {
            output.text
        }

        public func present(_ output: Output, input _: Input, preflight _: ToolPreflight?) -> ToolPresentation? {
            func rows(_ items: [Code.ReportRow]) -> [BlueprintViews.ReportRow] {
                items.map { .init(key: $0.key, display: $0.display, path: $0.path, line: $0.line, count: $0.count) }
            }
            let view = BlueprintViews.ReportView(
                symbols: output.symbols,
                hubs: rows(output.hubs),
                crossings: output.crossings.map { .init(from: $0.from, to: $0.to, edges: $0.edges) },
                uncertainOnly: rows(output.uncertain_only),
                unreferenced: rows(output.unreferenced),
                unreferencedTotal: output.unreferenced_total
            )
            return (try? BlueprintViews.report(view)).map { ToolPresentation($0) }
        }
    }

    @Tool("contains")
    struct Contains: Tool {
        @JSONSchema
        public struct Input: HashableSource {
            /// Text to find inside the code: a CSS variable, a phrase, a call.
            public let text: String
            /// Materials to search; default all.
            public let materials: [Code.Material]?
            /// Leave out lines containing any of these.
            public let exclude: [String]?
            public let ignore_case: Bool?
            /// Leave out test and benchmark modules.
            public let sources_only: Bool?
            /// Match lines listed in the text; every place is counted. Default 60.
            public let limit: Int?
            public let path: String?

            public init(text: String, materials: [Code.Material]? = nil, exclude: [String]? = nil, ignore_case: Bool? = nil,
                        sources_only: Bool? = nil, limit: Int? = nil, path: String? = nil) {
                self.text = text
                self.materials = materials
                self.exclude = exclude
                self.ignore_case = ignore_case
                self.sources_only = sources_only
                self.limit = limit
                self.path = path
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let text: String
            public let total: Int
            /// Places holding matches, most first; a key can be expanded to follow it.
            public let places: [Code.ContentPlace]
            public let rendered: String
        }

        public static let purpose =
            "Find text inside the code (strings, comments, code) and see which symbols hold it, most first. The code find tool matches names; this matches contents, e.g. a CSS variable used in components."
        public static let risk: ActionRisk = .observe

        public init() {}

        public func call(_ input: Input, in context: CapabilityContext) async throws -> Output {
            let root = try Code.packageRoot(path: input.path, in: context)
            let index = try await context.require(Code.Runtime.self).index(root: root)
            let materials = input.materials.map { Set($0.compactMap { Blueprint.Material(rawValue: $0.rawValue) }) }
                ?? Set(Blueprint.Material.allCases)
            let result = index.contains(
                Blueprint.ContainsRequest(
                    text: input.text,
                    materials: materials,
                    excluding: input.exclude ?? [],
                    ignoreCase: input.ignore_case ?? false,
                    sourcesOnly: input.sources_only ?? false,
                    limit: min(max(input.limit ?? 60, 1), 500)
                )
            )
            return Output(
                text: result.text,
                total: result.total,
                places: result.hits.map { hit in
                    Code.ContentPlace(
                        key: hit.symbol?.key,
                        display: hit.symbol?.display ?? "(file level)",
                        path: hit.path,
                        line: hit.symbol?.line ?? 0,
                        count: hit.count
                    )
                },
                rendered: BlueprintText.contains(result)
            )
        }

        public func render(_ output: Output, input _: Input) -> String? {
            output.rendered
        }

        /// Every place holding the text, under the answer.
        public func present(_ output: Output, input _: Input, preflight _: ToolPreflight?) -> ToolPresentation? {
            let rows = output.places.map {
                BlueprintViews.ReportRow(key: $0.key ?? "", display: $0.display, path: $0.path, line: $0.line, count: $0.count)
            }
            return (try? BlueprintViews.places(text: output.text, total: output.total, places: rows)).map { ToolPresentation($0) }
        }
    }
}
