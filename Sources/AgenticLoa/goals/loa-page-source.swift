import Agentic
import Foundation
import Loa
import Primitives

/// A page's source as a writer submits it: one page, `page <name> { … }`, checked for shape
/// before anything is written.
struct LoaPageSource: Sendable {
    struct Failure: Error, Sendable, CustomStringConvertible {
        let description: String
    }

    let name: String
    let source: String

    init(name: String, source: String) {
        self.name = name
        self.source = source
    }

    /// The new source from `source`, or from `edit` applied to the current page `page`.
    init(
        page: String?,
        source: String?,
        edit: [LoaLang.Programs.Run.Edit]?,
        current: [LoaPage]
    ) throws {
        let text: String
        if let source {
            text = source
        } else {
            guard let page else {
                throw Failure(description: "An edit needs the page it changes.")
            }
            guard let existing = current.first(where: { $0.name == page }) else {
                throw Failure(description: "The goal has no page '\(page)'; write it with source.")
            }
            text = try Self.apply(edit ?? [], to: existing.source, page: page)
        }

        let program = try Loa.parse(text)
        guard program.pages.count == 1, program.statements.isEmpty, let declared = program.pages.first else {
            throw Failure(description: "A page file holds one page, `page <name> { … }`, and no statements outside it.")
        }
        if let page, page != declared.name {
            throw Failure(description: "The source declares page '\(declared.name)', not '\(page)'.")
        }
        self.init(name: declared.name, source: text)
    }

    /// Each `old` must occur exactly once in the page, in turn.
    static func apply(_ edits: [LoaLang.Programs.Run.Edit], to source: String, page: String) throws -> String {
        var text = source
        for (index, edit) in edits.enumerated() {
            let occurrences = text.components(separatedBy: edit.old).count - 1
            guard occurrences == 1 else {
                let found = occurrences == 0 ? "does not occur" : "occurs \(occurrences) times"
                throw Failure(description: "Edit \(index + 1) of \(page): its old text \(found) in the current page; it must occur exactly once.")
            }
            text = text.replacingOccurrences(of: edit.old, with: edit.new)
        }
        return text
    }

    /// `verify@3` or `3` as a revision number; nil when there is no base.
    static func revision(_ base: String?, page: String) throws -> Int? {
        guard let base, !base.isEmpty else { return nil }
        let parts = base.split(separator: "@", omittingEmptySubsequences: false)
        if parts.count == 2, parts[0] != page {
            throw Failure(description: "The base '\(base)' is for page '\(parts[0])', not '\(page)'.")
        }
        guard let number = Int(parts.last ?? ""), number > 0 else {
            throw Failure(description: "A base is a revision such as '\(page)@3'.")
        }
        return number
    }

    /// The goal's program: one file per page, in program order.
    static func sources(_ pages: [LoaPage]) -> Loa.Sources {
        sources(pages.map { LoaPageSource(name: $0.name, source: $0.source) })
    }

    static func sources(_ pages: [LoaPageSource]) -> Loa.Sources {
        Loa.Sources(pages.map { .init(name: "\($0.name).\(Loa.fileExtension)", text: $0.source) })
    }
}

extension LoaPage {
    /// `survey@2 by agent`.
    var line: String { "\(reference) by \(author)" }
}

extension LoaLang.Programs.Run.Output {
    /// Nothing ran: the page or program did not parse or check.
    static func invalid(_ message: String, pages: [LoaPage]) -> Self {
        .init(
            status: "invalid",
            message: message,
            diagnostics: [],
            values: .object([:]),
            calls: [],
            pages: pages.map(\.line),
            source: nil
        )
    }
}
