import Agentic
import Blueprint
import BlueprintText
import Foundation
import Macros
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
        public let via: String?
        public let path: String
        public let line: Int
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
            public let declarations: Int
            /// Edge counts by basis: `lexical 12`, `unresolved 3`.
            public let edges: [String]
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
                declarations: outline.entries.count,
                edges: outline.bases.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" },
                text: BlueprintText.outline(outline)
            )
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
                        via: row.via,
                        path: row.site.path,
                        line: row.site.line
                    )
                },
                frontier: page.frontier.map(\.symbol.key),
                text: BlueprintText.page(page)
            )
        }

        public func render(_ output: Output, input: Input) -> String? {
            guard output.page < output.pages else {
                return output.text
            }
            return output.text
                + "\n[\(Self.definition.identifier.rawValue) {\"symbol\": \"\(output.focus.key)\", \"page\": \(output.page + 1)} continues.]"
        }
    }
}
