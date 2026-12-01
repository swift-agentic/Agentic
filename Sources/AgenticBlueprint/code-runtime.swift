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

    /// Indexes per package root, reused until a source file's size or modification time changes.
    actor Runtime {
        private struct Entry {
            var stamp: [String]
            var index: Blueprint.Index
        }

        private var entries: [String: Entry] = [:]

        public init() {}

        public func index(root: URL) throws -> Blueprint.Index {
            let workspace = try Blueprint.Workspace.discover(root: root)
            let stamp = workspace.sources.map { source -> String in
                let metadata = try? FileInspector(source.url).inspect()
                let modified = metadata?.modifiedAt?.timeIntervalSince1970 ?? 0
                return "\(source.path)|\(modified)|\(metadata?.byteCount ?? -1)"
            }
            if let entry = entries[workspace.root.path], entry.stamp == stamp {
                return entry.index
            }
            let index = try workspace.index()
            entries[workspace.root.path] = Entry(stamp: stamp, index: index)
            return index
        }
    }

    /// The package to map: the nearest `Package.swift` at or above `path`, inside the workspace.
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
        case let .ambiguous(ids):
            let names = ids.prefix(8).map { "\(index.symbols[$0].display) (\(index.symbols[$0].key))" }
            throw Failure.ambiguous_symbol("\(query) matches \(ids.count) symbols: " + names.joined(separator: "; "))
        }
    }
}
