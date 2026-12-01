import Agentic

public extension Code.Instructions {
    @Instruction
    enum Reading: Instruction {
        private static let find = Code.Tools.Find.definition.identifier.rawValue
        private static let outline = Code.Tools.Outline.definition.identifier.rawValue
        private static let expand = Code.Tools.Expand.definition.identifier.rawValue

        public static let content = """
        Use the code tools before reading files to find where something is declared and
        who uses it: \(find) for a name, \(outline) for one file, \(expand) for the
        callers or callees of one symbol. Pass keys from \(find) to \(expand).
        Every edge has a basis. lexical, qualified and labels are resolved and are the
        sites a change must update. dispatch is a call through a protocol; it reaches
        every conformer. candidates and unresolved were not resolved: read those sites
        before relying on them, and never report them as confirmed references.
        """
    }
}
