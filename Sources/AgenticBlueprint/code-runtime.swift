import Agentic
import Blueprint
import Foundation
import IO
import Workspace

public extension Code {
    enum Failure: Error, Sendable, LocalizedError, CustomStringConvertible {
        case workspace_required
        case path_outside_workspace(String)
        case no_such_file(String)
        case no_symbol(String)
        case ambiguous_symbol(String)

        public var description: String {
            switch self {
            case .workspace_required:
                return "workspace_required: the code tools map the package of the current workspace"
            case let .path_outside_workspace(path):
                return "path_outside_workspace: \(path)"
            case let .no_such_file(path):
                return "no_such_file: \(path) is not a source file of this package; \(Code.Tools.Find.definition.identifier.rawValue) lists symbols with their paths"
            case let .no_symbol(query):
                return "no_symbol: nothing matches \(query); use \(Code.Tools.Find.definition.identifier.rawValue)"
            case let .ambiguous_symbol(text):
                return "ambiguous_symbol: \(text)"
            }
        }

        public var errorDescription: String? { description }
    }

    /// Indexes per package root, reused until a source file's size or
    /// modification time changes. The cache is shared by every session in
    /// the process, so a view opened from a tool's result reuses its index.
    actor Runtime {
        public init() {}

        public func index(root: URL) throws -> Blueprint.Index {
            let workspace = try Blueprint.Workspace.discover(root: root)
            let stamp = workspace.sources.map { source -> String in
                let metadata = try? FileInspector(source.url).inspect()
                let modified = metadata?.modifiedAt?.timeIntervalSince1970 ?? 0
                return "\(source.path)|\(modified)|\(metadata?.byteCount ?? -1)"
            }
            if let index = IndexCache.shared.index(root: workspace.root.path, stamp: stamp) {
                return index
            }
            let index = try workspace.index()
            IndexCache.shared.store(index, root: workspace.root.path, stamp: stamp)
            return index
        }

        /// The last index built for `root`, without checking files: for a view
        /// opened right after the tool call that built it.
        public nonisolated static func cachedIndex(root: String) -> Blueprint.Index? {
            IndexCache.shared.latest(root: root)
        }
    }

    /// Process-wide index store behind a lock.
    final class IndexCache: @unchecked Sendable {
        static let shared = IndexCache()

        private struct Entry {
            var stamp: [String]
            var index: Blueprint.Index
        }

        private let lock = NSLock()
        private var entries: [String: Entry] = [:]

        func index(root: String, stamp: [String]) -> Blueprint.Index? {
            lock.withLock {
                guard let entry = entries[root], entry.stamp == stamp else { return nil }
                return entry.index
            }
        }

        func latest(root: String) -> Blueprint.Index? {
            lock.withLock { entries[root]?.index }
        }

        func store(_ index: Blueprint.Index, root: String, stamp: [String]) {
            lock.withLock { entries[root] = Entry(stamp: stamp, index: index) }
        }
    }

    /// What to map: the monorepo holding `path`, or the nearest package, inside the workspace.
    static func packageRoot(
        path: String?,
        in context: CapabilityContext
    ) throws -> URL {
        guard let workspace = context.workspace else {
            throw Failure.workspace_required
        }
        let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let relative = raw.isEmpty ? "." : raw
        _ = try workspace.authorize(relative, capability: .read)
        let start = URL(fileURLWithPath: relative, relativeTo: workspace.absoluteURL).standardizedFileURL
        let rootPath = workspace.rootURL.standardizedFileURL.path
        guard start.path.hasPrefix(rootPath) else {
            throw Failure.path_outside_workspace(relative)
        }
        // A monorepo inside the workspace maps whole, so its packages see each other.
        let world = Blueprint.Workspace.worldRoot(containing: start)
        if world.path.hasPrefix(rootPath) {
            return world
        }
        let package = Blueprint.Workspace.packageRoot(containing: start)
        return package.path.hasPrefix(rootPath) ? package : start
    }

    static func symbol(
        _ query: String,
        in index: Blueprint.Index
    ) throws -> Int {
        switch index.lookup(query) {
        case let .found(id):
            return id
        case .missing:
            throw Failure.no_symbol(query)
        case let .similar(ids):
            let close = ids.prefix(5).map { "\(index.symbols[$0].display) (\(index.symbols[$0].key))" }
            throw Failure.no_symbol(query + "; close: " + close.joined(separator: "; "))
        case let .ambiguous(ids):
            let names = ids.prefix(8).map { "\(index.symbols[$0].display) (\(index.symbols[$0].key))" }
            throw Failure.ambiguous_symbol("\(query) matches \(ids.count) symbols: " + names.joined(separator: "; "))
        }
    }
}
