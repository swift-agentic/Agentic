import Agentic

public extension Code.Instructions {
    @Instruction
    enum Reading: Instruction {
        private static let find = Code.Tools.Find.definition.identifier.rawValue
        private static let outline = Code.Tools.Outline.definition.identifier.rawValue
        private static let expand = Code.Tools.Expand.definition.identifier.rawValue
        private static let report = Code.Tools.Report.definition.identifier.rawValue
        private static let contains = Code.Tools.Contains.definition.identifier.rawValue

        public static let content = """
        Use the code tools before reading files to find where something is declared and
        who uses it: \(find) for a name, \(outline) for one file, \(expand) for the
        callers or callees of one symbol, \(report) for what matters in the whole
        package (most-used symbols, module crossings, unreferenced declarations),
        \(contains) for text inside the code (a CSS variable in strings, a phrase in
        comments) mapped to the symbols holding it.
        Pass keys from \(find) to \(expand).
        Every edge has a basis. lexical, qualified and labels are resolved and are the
        sites a change must update; inferred is resolved through declared types along
        a chain. dispatch is a call through a protocol; it reaches every conformer.
        candidates and unresolved were not resolved: read those sites before relying
        on them, and never report them as confirmed references. A row deeper than one
        hop carries its path's certainty: only as certain as its weakest hop.
        """
    }
}
