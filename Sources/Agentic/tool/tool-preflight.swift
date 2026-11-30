import Difference
import Foundation
import Macros
import Reporting
import Schema
import Workspace

@JSONSchema
public struct ToolPreflight:
    Sendable,
    Codable,
    Hashable,
    CustomStringConvertible
{
    public let tool: ToolIdentifier
    public let risk: ActionRisk
    public let summary: String
    public let mayChangeSource: Bool?

    public let access: Access
    public let estimates: Estimates
    public let preview: Preview

    public let sideEffects: [String]
    public let policyChecks: [String]
    public let warnings: [String]

    public init(
        tool: ToolIdentifier,
        risk: ActionRisk,
        summary: String,
        access: Access = .none,
        estimates: Estimates = .none,
        preview: Preview = .none,
        mayChangeSource: Bool? = nil,
        sideEffects: [String] = [],
        policyChecks: [String] = [],
        warnings: [String] = []
    ) {
        self.tool = tool
        self.risk = risk
        self.summary = summary
        self.access = access
        self.estimates = estimates
        self.preview = preview
        self.mayChangeSource = mayChangeSource
        self.sideEffects = sideEffects
        self.policyChecks = policyChecks
        self.warnings = warnings
    }

    public var mayInvalidateSourceState: Bool {
        mayChangeSource ?? risk.isMutating
    }

    public var description: String {
        var lines = [
            "tool: \(tool.rawValue)",
            "risk: \(risk.rawValue)",
            "summary: \(summary)",
        ]

        if let mayChangeSource {
            lines.append("may change source: \(mayChangeSource)")
        }

        if !access.roots.isEmpty {
            lines.append(
                "roots: \(access.roots.joined(separator: ", "))"
            )
        }

        if !access.capabilities.isEmpty {
            lines.append(
                "capabilities: \(access.capabilities.map(\.rawValue).joined(separator: ", "))"
            )
        }

        if !access.targets.isEmpty {
            lines.append(
                "targets: \(access.targets.joined(separator: ", "))"
            )
        }

        if access.includesHidden {
            lines.append(
                "includes hidden paths"
            )
        }

        if access.followsSymlinks {
            lines.append(
                "follows symlinks"
            )
        }

        for section in preview.sections {
            lines.append(
                "preview \(section.title.lowercased()): \(section.content.summary)"
            )
        }

        if estimates.write.count > 0 {
            lines.append(
                "estimated writes: \(estimates.write.count)"
            )
        }

        if let bytes = estimates.maximumByteCount {
            lines.append(
                "estimated bytes: \(bytes)"
            )
        }

        if let entries = estimates.scan.entries {
            lines.append(
                "estimated scan entries: \(entries)"
            )
        }

        if let readLines = estimates.read.lines {
            lines.append(
                "estimated read lines: \(readLines)"
            )
        }

        if let runtime = estimates.runtime {
            lines.append(
                "estimated runtime: \(runtime)s"
            )
        }

        if !policyChecks.isEmpty {
            lines.append(
                "policy checks: \(policyChecks.joined(separator: ", "))"
            )
        }

        if !warnings.isEmpty {
            lines.append(
                "warnings: \(warnings.joined(separator: ", "))"
            )
        }

        if !sideEffects.isEmpty {
            lines.append(
                "side effects: \(sideEffects.joined(separator: ", "))"
            )
        }

        return lines.joined(
            separator: "\n"
        )
    }
}

public extension ToolPreflight {
    @JSONSchema
    struct Access:
        Sendable,
        Codable,
        Hashable
    {
        public let targets: [String]
        public let roots: [String]
        public let capabilities: [WorkspaceCapability]
        public let includesHidden: Bool
        public let followsSymlinks: Bool

        public init(
            targets: [String] = [],
            roots: [String] = [],
            capabilities: [WorkspaceCapability] = [],
            includesHidden: Bool = false,
            followsSymlinks: Bool = false
        ) {
            self.targets = targets
            self.roots = roots
            self.capabilities = capabilities
            self.includesHidden = includesHidden
            self.followsSymlinks = followsSymlinks
        }

        public static let none = Self()

        public var hasFilesystemAccess: Bool {
            !targets.isEmpty
            || !roots.isEmpty
            || !capabilities.isEmpty
        }
    }

    @JSONSchema
    struct Estimates:
        Sendable,
        Codable,
        Hashable
    {
        public let scan: Scan
        public let read: Read
        public let write: Write
        public let context: Context

        public let runtime: TimeInterval?
        public let bytes: Int?
        public let outputBytes: Int?

        public init(
            scan: Scan = .none,
            read: Read = .none,
            write: Write = .none,
            context: Context = .none,
            runtime: TimeInterval? = nil,
            bytes: Int? = nil,
            outputBytes: Int? = nil
        ) {
            self.scan = scan
            self.read = read
            self.write = write
            self.context = context
            self.runtime = runtime
            self.bytes = bytes
            self.outputBytes = outputBytes
        }

        public static let none = Self()

        public var maximumByteCount: Int? {
            [
                bytes,
                read.bytes,
                write.bytes,
                outputBytes,
                context.bytes,
            ]
            .compactMap {
                $0
            }
            .max()
        }

        @JSONSchema
        public struct Scan:
            Sendable,
            Codable,
            Hashable
        {
            public let entries: Int?
            public let depth: Int?

            public init(
                entries: Int? = nil,
                depth: Int? = nil
            ) {
                self.entries = entries
                self.depth = depth
            }

            public static let none = Self()
        }

        @JSONSchema
        public struct Read:
            Sendable,
            Codable,
            Hashable
        {
            public let bytes: Int?
            public let lines: Int?
            public let files: Int?

            public init(
                bytes: Int? = nil,
                lines: Int? = nil,
                files: Int? = nil
            ) {
                self.bytes = bytes
                self.lines = lines
                self.files = files
            }

            public static let none = Self()
        }

        @JSONSchema
        public struct Write:
            Sendable,
            Codable,
            Hashable
        {
            public let count: Int
            public let bytes: Int?
            public let changedLines: Int?

            public init(
                count: Int = 0,
                bytes: Int? = nil,
                changedLines: Int? = nil
            ) {
                self.count = count
                self.bytes = bytes
                self.changedLines = changedLines
            }

            public static let none = Self()
        }

        @JSONSchema
        public struct Context:
            Sendable,
            Codable,
            Hashable
        {
            public let bytes: Int?
            public let tokens: Int?
            public let files: Int?
            public let largestSourceTokens: Int?

            public init(
                bytes: Int? = nil,
                tokens: Int? = nil,
                files: Int? = nil,
                largestSourceTokens: Int? = nil
            ) {
                self.bytes = bytes
                self.tokens = tokens
                self.files = files
                self.largestSourceTokens = largestSourceTokens
            }

            public static let none = Self()
        }
    }

    /// What the call would do, as typed sections the reviewer sees before
    /// approving. Each section names its own menu entry ("Diff", "Event");
    /// renderers keep the content and lay it out when shown.
    struct Preview:
        Sendable,
        Codable,
        Hashable,
        JSONSchemaProviding
    {
        public let sections: [Section]

        public init(
            _ sections: [Section] = []
        ) {
            self.sections = sections
        }

        public static let none = Self()

        /// Presentation for the reviewer, never filled in by a model, so its
        /// schema stays open; `Difference` keeps its own exact schema.
        public static var jsonschema: JSONSchema {
            .any
        }

        public var isEmpty: Bool {
            sections.allSatisfy(\.content.isEmpty)
        }

        public var differences: [Difference] {
            sections.compactMap {
                guard case .difference(let difference) = $0.content else { return nil }
                return difference
            }
        }

        public var commands: [Command] {
            sections.compactMap {
                guard case .command(let command) = $0.content else { return nil }
                return command
            }
        }

        public struct Section:
            Sendable,
            Codable,
            Hashable
        {
            /// The menu entry, e.g. `Diff`, `Event`, `Command`.
            public let title: String
            public let content: Content

            public init(
                _ title: String,
                content: Content
            ) {
                self.title = title
                self.content = content
            }

            public static func difference(
                _ difference: Difference,
                title: String = "Diff"
            ) -> Self {
                .init(title, content: .difference(difference))
            }

            public static func command(
                _ command: Command,
                title: String = "Command"
            ) -> Self {
                .init(title, content: .command(command))
            }

            /// The document's own title names the entry unless one is given.
            public static func report(
                _ document: ReportDocument,
                title: String? = nil
            ) -> Self {
                .init(title ?? document.title, content: .report(document))
            }
        }

        public enum Content:
            Sendable,
            Codable,
            Hashable
        {
            case command(Command)
            case difference(Difference)
            case report(ReportDocument)

            public var isEmpty: Bool {
                switch self {
                case .command(let command):
                    return command.line.isEmpty
                case .difference(let difference):
                    return difference.isEmpty
                case .report(let document):
                    return document.blocks.isEmpty
                }
            }

            /// One line for logs and the model-facing preflight description.
            public var summary: String {
                switch self {
                case .command(let command):
                    return command.line
                case .difference(let difference):
                    return difference.changeSummary
                case .report(let document):
                    return document.title
                }
            }

            /// One key naming the kind, holding the payload: `{"command":{"line":…}}`.
            private enum Kind: String, CodingKey {
                case command, difference, report
            }

            /// Previews stored before the named form: `{"command":{"_0":{…}}}`.
            private enum Positional: String, CodingKey {
                case _0
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: Kind.self)
                guard let kind = container.allKeys.first, container.allKeys.count == 1 else {
                    throw DecodingError.dataCorrupted(
                        .init(codingPath: decoder.codingPath, debugDescription: "Preview content is one key: command, difference or report.")
                    )
                }
                func payload<T: Decodable>(_ type: T.Type) throws -> T {
                    if let positional = try? container.nestedContainer(keyedBy: Positional.self, forKey: kind),
                       positional.contains(._0)
                    {
                        return try positional.decode(T.self, forKey: ._0)
                    }
                    return try container.decode(T.self, forKey: kind)
                }
                switch kind {
                case .command: self = .command(try payload(Command.self))
                case .difference: self = .difference(try payload(Difference.self))
                case .report: self = .report(try payload(ReportDocument.self))
                }
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: Kind.self)
                switch self {
                case .command(let command): try container.encode(command, forKey: .command)
                case .difference(let difference): try container.encode(difference, forKey: .difference)
                case .report(let document): try container.encode(document, forKey: .report)
                }
            }
        }

        /// A command line as it will run; renderers tokenize it for display.
        public struct Command:
            Sendable,
            Codable,
            Hashable
        {
            public let line: String
            public let workingDirectory: String?

            public init(
                _ line: String,
                workingDirectory: String? = nil
            ) {
                self.line = line
                self.workingDirectory = workingDirectory
            }
        }

        @JSONSchema
        public struct Difference:
            Sendable,
            Codable,
            Hashable
        {
            public let title: String?
            /// Text presentation; the prepared Writers plan is authoritative.
            public let layout: DifferenceLayout
            /// Source-backed text difference for richer review rendering.
            /// Presentation-only; prepared operations remain authoritative.
            public let source: TextDifference?
            /// Ordered, bounded semantic sections for multi-file review.
            public let sections: [Section]?
            /// Native structural projection, produced by the source difference.
            public let tree: TreeDifferenceLayout?
            /// Native graph projection; never authoritative for execution.
            public let graph: GraphDifferenceLayout?

            public init(
                title: String? = nil,
                layout: DifferenceLayout = .init(lines: []),
                tree: TreeDifferenceLayout? = nil,
                graph: GraphDifferenceLayout? = nil
            ) {
                self.title = title
                self.layout = layout
                self.source = nil
                self.sections = nil
                self.tree = tree
                self.graph = graph
            }

            /// Construct both representations from the same text difference.
            /// Avoid independently supplied layouts that could contradict it.
            public init(
                title: String? = nil,
                source: TextDifference,
                tree: TreeDifferenceLayout? = nil,
                graph: GraphDifferenceLayout? = nil
            ) {
                self.title = title
                self.layout = DifferenceLayout.make(source, options: .full)
                self.source = source
                self.sections = nil
                self.tree = tree
                self.graph = graph
            }

            @JSONSchema
            public struct Section: Sendable, Codable, Hashable {
                /// Stable prepared-operation identity, not a row index.
                public let id: String
                /// Stable source node identity from the prepared difference.
                public let nodeID: String
                /// Authorized presentation path, never a canonical filesystem URL.
                public let path: String
                /// Contains only permitted review rows and their coordinates.
                public let projection: DifferenceLayout.Projection

                public init(
                    id: String,
                    nodeID: String,
                    path: String,
                    projection: DifferenceLayout.Projection
                ) {
                    self.id = id
                    self.nodeID = nodeID
                    self.path = path
                    self.projection = projection
                }
            }

            public init(
                title: String? = nil,
                layout: DifferenceLayout,
                sections: [Section],
                tree: TreeDifferenceLayout? = nil,
                graph: GraphDifferenceLayout? = nil
            ) {
                self.title = title
                self.layout = layout
                self.source = nil
                self.sections = sections
                self.tree = tree
                self.graph = graph
            }

            public var tree_layout: TreeDifferenceLayout? { tree }
            public var graph_layout: GraphDifferenceLayout? { graph }

            /// Canonical presentation aggregation belongs to Difference.
            public var presentation: DifferencePresentation {
                .init(text: layout, tree: tree, graph: graph)
            }

            public var changeSummary: String {
                presentation.changeSummary
            }

            public var isEmpty: Bool {
                presentation.isEmpty &&
                    (sections?.allSatisfy { $0.projection.rows.isEmpty } ?? true)
            }
        }
    }
}

