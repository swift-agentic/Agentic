import Agentic
import Foundation
import IO
import Loa
import Readers
import Workspace
import Writers
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Loa goals on disk: one directory per workspace, one per goal, the pages as files.
///
/// ```
/// <workspaces>/<workspace>/
///     goals.jsonl                 // id and title of every goal
///     <goal-id>/
///         sources/<page>.loa      // the current pages
///         objects/<hash>.loa      // every version, create-only
///         log.jsonl               // revisions and runs, append-only
///         ledger.json             // the Loa ledger, replaced after each run
/// ```
///
/// Every change to a page becomes a revision with an author, whoever made it: a write
/// through `LoaLang.Programs.Run` is the agent's; a file changed outside (an editor, the pane)
/// is picked up as a revision by `outside` the next time the goal is read. The host
/// installs one store as a `CapabilityServices` service.
public actor LoaGoals {
    /// The directory that holds one folder per workspace (`AgentRuntimeStorageLayout.workspacesdir`).
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    /// The invocation metadata key a host sets to the person a run is for (`levi` at the
    /// terminal or in the pane). Without it, a write is the agent's. Metadata comes from
    /// the host, never from the model, so the model cannot claim to be someone else.
    public static let authorMetadataKey = "loa_author"

    /// The workspace's folder: its root's name plus a hash of its path, so two checkouts
    /// with the same name stay apart. Without a workspace: `none`.
    public func workspaceDirectory(for workspace: WorkspaceContext?) -> URL {
        guard let workspace else {
            return directory.appendingPathComponent("none", isDirectory: true)
        }
        let root = workspace.rootURL.standardizedFileURL
        let name = root.lastPathComponent
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let hash = Loa.stableHash(root.path).prefix(8)
        return directory.appendingPathComponent("\(String(name))-\(hash)", isDirectory: true)
    }

    /// The goal with this title in the workspace, created when there is none. The title is
    /// what the model and Levi call it; the directory gets a computed id.
    public func goal(titled title: String, in workspace: WorkspaceContext?) throws -> LoaGoal {
        let root = workspaceDirectory(for: workspace)
        let index = root.appendingPathComponent("goals.jsonl", isDirectory: false)
        return try LoaFiles.locked(root) {
            let known: [LoaGoal.Entry] = try LoaFiles.lines(index)
            if let entry = known.last(where: { $0.title == title }) {
                return LoaGoal(id: entry.id, title: entry.title, directory: root.appendingPathComponent(entry.id, isDirectory: true))
            }
            let entry = LoaGoal.Entry(id: LoaGoal.newID(), title: title, createdAt: Date())
            try LoaFiles.append(entry, to: index)
            let goal = LoaGoal(id: entry.id, title: title, directory: root.appendingPathComponent(entry.id, isDirectory: true))
            try FileSystem.default.directory.create(goal.sources)
            try FileSystem.default.directory.create(goal.objects)
            return goal
        }
    }

    /// The goal's pages in program order (the order each was first written), after
    /// picking up files changed outside as revisions.
    public func pages(of goal: LoaGoal) throws -> [LoaPage] {
        try LoaFiles.locked(goal.directory) {
            try synchronized(goal)
        }
    }

    /// Writes a page as a new revision by `author`. `base` (`verify@3`) is the revision the
    /// writer saw; when the page has moved past it, nothing is written and the result says
    /// so with the current page. Identical source makes no revision.
    public func write(
        _ source: String,
        page name: String,
        base: Int?,
        author: String,
        to goal: LoaGoal
    ) throws -> LoaWrite {
        try LoaFiles.locked(goal.directory) {
            let pages = try synchronized(goal)
            let current = pages.first { $0.name == name }
            if let base, let current, current.revision != base {
                return .stale(current)
            }
            if let current, current.source == source {
                return .unchanged(current)
            }
            let page = try record(
                source,
                page: name,
                revision: (current?.revision ?? 0) + 1,
                author: author,
                in: goal
            )
            return .written(page, previous: current)
        }
    }

    /// The goal's ledger; empty before its first run.
    public func ledger(of goal: LoaGoal) throws -> Loa.Ledger {
        let read = try DataFileReader(goal.ledgerfile).read(options: .init(missingFilePolicy: .returnEmpty))
        guard !read.data.isEmpty else { return .init() }
        return try JSONDecoder().decode(Loa.Ledger.self, from: read.data)
    }

    /// Stores the ledger after a run and logs which revision of each page it ran.
    public func store(_ ledger: Loa.Ledger, run: Int, pages: [LoaPage], of goal: LoaGoal) throws {
        try LoaFiles.locked(goal.directory) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try FileWriter(goal.ledgerfile).write(try encoder.encode(ledger), options: .overwriteWithoutBackup)
            try LoaFiles.append(
                LoaGoal.Event.run(.init(run: run, pages: pages.map(\.reference), at: Date())),
                to: goal.logfile
            )
        }
    }

    /// The log: every revision and run, in order.
    public func events(of goal: LoaGoal) throws -> [LoaGoal.Event] {
        try LoaFiles.lines(goal.logfile)
    }

    // MARK: Files

    /// Current pages from the log, with outside changes recorded first: a page file whose
    /// content differs from its latest revision, or a page file the log does not know.
    private func synchronized(_ goal: LoaGoal) throws -> [LoaPage] {
        var latest: [String: LoaGoal.Revision] = [:]
        var order: [String] = []
        for case .revision(let revision) in try events(of: goal) {
            if latest[revision.page] == nil { order.append(revision.page) }
            latest[revision.page] = revision
        }

        var pages: [LoaPage] = []
        for name in order {
            guard let revision = latest[name] else { continue }
            let file = goal.sourcefile(name)
            guard FileSystem.default.exists(file) else {
                // Removed outside: the page is gone from the program; its versions stay.
                continue
            }
            let text = try TextFileReader(file).read(options: .init(missingFilePolicy: .returnEmpty)).text
            if Loa.stableHash(text) != revision.hash {
                pages.append(try record(text, page: name, revision: revision.revision + 1, author: "outside", in: goal, writeSource: false))
            } else {
                pages.append(.init(name: name, revision: revision.revision, hash: revision.hash, author: revision.author, source: text))
            }
        }

        let files = FileSystem.default.exists(goal.sources)
            ? try FileSystem.default.directory.contents(goal.sources)
            : []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where file.pathExtension == Loa.fileExtension {
            let name = file.deletingPathExtension().lastPathComponent
            guard latest[name] == nil else { continue }
            let text = try TextFileReader(file).read(options: .init(missingFilePolicy: .returnEmpty)).text
            pages.append(try record(text, page: name, revision: 1, author: "outside", in: goal, writeSource: false))
        }
        return pages
    }

    /// Writes the version object (create-only, once per content), the current file, and
    /// the log entry.
    private func record(
        _ source: String,
        page name: String,
        revision: Int,
        author: String,
        in goal: LoaGoal,
        writeSource: Bool = true
    ) throws -> LoaPage {
        let hash = Loa.stableHash(source)
        let object = goal.objects.appendingPathComponent("\(hash).\(Loa.fileExtension)", isDirectory: false)
        if !FileSystem.default.exists(object) {
            try FileWriter(object).write(source)
        }
        if writeSource {
            try FileWriter(goal.sourcefile(name)).write(source, options: .overwriteWithoutBackup)
        }
        try LoaFiles.append(
            LoaGoal.Event.revision(.init(page: name, revision: revision, hash: hash, author: author, at: Date())),
            to: goal.logfile
        )
        return .init(name: name, revision: revision, hash: hash, author: author, source: source)
    }
}

/// One goal: its title and where it lives.
public struct LoaGoal: Sendable, Hashable {
    public let id: String
    public let title: String
    public let directory: URL

    public var sources: URL { directory.appendingPathComponent("sources", isDirectory: true) }
    public var objects: URL { directory.appendingPathComponent("objects", isDirectory: true) }
    public var logfile: URL { directory.appendingPathComponent("log.jsonl", isDirectory: false) }
    public var ledgerfile: URL { directory.appendingPathComponent("ledger.json", isDirectory: false) }

    public func sourcefile(_ page: String) -> URL {
        sources.appendingPathComponent("\(page).\(Loa.fileExtension)", isDirectory: false)
    }

    /// Time-ordered and short: base-36 milliseconds, then four random characters.
    static func newID() -> String {
        let milliseconds = UInt64(Date().timeIntervalSince1970 * 1000)
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        let suffix = String((0..<4).map { _ in alphabet.randomElement()! })
        return String(milliseconds, radix: 36) + "-" + suffix
    }

    struct Entry: Codable {
        let id: String
        let title: String
        let createdAt: Date
    }

    public struct Revision: Sendable, Codable, Hashable {
        public let page: String
        public let revision: Int
        public let hash: String
        /// `agent`, `outside`, or whoever wrote it.
        public let author: String
        public let at: Date
    }

    public struct Run: Sendable, Codable, Hashable {
        /// The ledger's run number.
        public let run: Int
        /// The revision of each page it ran (`survey@2`).
        public let pages: [String]
        public let at: Date
    }

    /// One log line: `{"kind":"revision","page":"survey","revision":2,…}` or
    /// `{"kind":"run","run":3,"pages":["survey@2"],…}`.
    public enum Event: Sendable, Codable, Hashable {
        case revision(Revision)
        case run(Run)

        private enum Kind: String, Codable {
            case revision
            case run
        }

        private enum Keys: String, CodingKey {
            case kind
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            switch try container.decode(Kind.self, forKey: .kind) {
            case .revision:
                self = .revision(try Revision(from: decoder))
            case .run:
                self = .run(try Run(from: decoder))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .revision(let revision):
                try container.encode(Kind.revision, forKey: .kind)
                try revision.encode(to: encoder)
            case .run(let run):
                try container.encode(Kind.run, forKey: .kind)
                try run.encode(to: encoder)
            }
        }
    }
}

/// A page at its current revision.
public struct LoaPage: Sendable, Hashable {
    public let name: String
    public let revision: Int
    public let hash: String
    public let author: String
    public let source: String

    /// `survey@2`.
    public var reference: String { "\(name)@\(revision)" }
}

/// What a write did.
public enum LoaWrite: Sendable {
    case written(LoaPage, previous: LoaPage?)
    /// The same source as the current revision: nothing new.
    case unchanged(LoaPage)
    /// The page moved past the writer's base; nothing was written.
    case stale(LoaPage)
}

/// JSON lines and the advisory lock, on Levi's IO libraries.
enum LoaFiles {
    static func lines<Value: Decodable>(_ url: URL) throws -> [Value] {
        let text = try TextFileReader(url).read(options: .init(missingFilePolicy: .returnEmpty)).text
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try text.split(separator: "\n").map { line in
            try decoder.decode(Value.self, from: Data(line.utf8))
        }
    }

    static func append<Value: Encodable>(_ value: Value, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let line = String(decoding: try encoder.encode(value), as: UTF8.self)
        let existing = try TextFileReader(url).read(options: .init(missingFilePolicy: .returnEmpty)).text
        try FileWriter(url).write(existing + line + "\n", options: .overwriteWithoutBackup)
    }

    /// Runs `operation` holding an exclusive lock on `<directory>/.lock`, so the app and the
    /// CLI never write a goal at the same time.
    static func locked<T>(_ directory: URL, _ operation: () throws -> T) throws -> T {
        try FileSystem.default.directory.create(directory)
        let lockfile = directory.appendingPathComponent(".lock", isDirectory: false)
        let descriptor = lockfile.path.withCString {
            open($0, O_CREAT | O_RDWR | O_CLOEXEC, mode_t(0o600))
        }
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer {
            _ = flock(descriptor, LOCK_UN)
            _ = close(descriptor)
        }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return try operation()
    }
}
