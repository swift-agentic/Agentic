import MacroEngine
import Primitives
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct AgentMacro:
    MemberMacro,
    ExtensionMacro
{
    public static func expansion(
        of _: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try DeclarationMacroEngine<
            AgentMacroSpecification
        >.members(
            of: declaration,
            macroName: "Agent",
            lexicalContext: context.lexicalContext
        )
    }

    public static func expansion(
        of _: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try DeclarationMacroEngine<
            AgentMacroSpecification
        >.extensions(
            of: declaration,
            type: type,
            conformingTo: protocols,
            macroName: "Agent",
            lexicalContext: context.lexicalContext
        )
    }
}

public struct InferenceMacro:
    MemberMacro,
    ExtensionMacro
{
    public static func expansion(
        of attribute: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        _ = try inferenceMacroKind(
            from: attribute
        )

        return try DeclarationMacroEngine<
            InferenceMacroSpecification
        >.members(
            of: declaration,
            macroName: "Inference",
            lexicalContext: context.lexicalContext
        )
    }

    public static func expansion(
        of attribute: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        switch try inferenceMacroKind(
            from: attribute
        ) {
        case .generative:
            return try DeclarationMacroEngine<
                InferenceMacroSpecification
            >.extensions(
                of: declaration,
                type: type,
                conformingTo: protocols,
                macroName: "Inference",
                lexicalContext: context.lexicalContext
            )

        case .decision:
            let inferenceExtensions = try DeclarationMacroEngine<
                InferenceMacroSpecification
            >.extensions(
                of: declaration,
                type: type,
                conformingTo: protocols,
                macroName: "Inference",
                lexicalContext: context.lexicalContext
            )

            let decisionExtensions = try DeclarationMacroEngine<
                DecisionInferenceMacroSpecification
            >.extensions(
                of: declaration,
                type: type,
                conformingTo: protocols,
                macroName: "Inference",
                lexicalContext: context.lexicalContext
            )

            return inferenceExtensions
                + decisionExtensions
        }
    }
}

public struct ProgramMacro:
    MemberMacro,
    ExtensionMacro
{
    public static func expansion(
        of _: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try DeclarationMacroEngine<
            ProgramMacroSpecification
        >.members(
            of: declaration,
            macroName: "Program",
            lexicalContext: context.lexicalContext
        ) { declarationContext in
            let members = try ProgramMacroSpecification.members(
                in: declarationContext
            )
            let scoped = declaration.attributes.contains { item in
                guard let attribute = item.as(AttributeSyntax.self) else {
                    return false
                }
                return attribute.attributeName.trimmedDescription == "DomainMember"
            }
            if scoped {
                return members
            }
            return members + [
                catalogFactoryDeclaration(
                    in: declarationContext,
                    category: "Programs",
                    declaration: ".program(Self.definition)",
                    installer: defaultConstructionInstaller(
                        for: declaration,
                        expression:
                            "{ sink in sink.install(Self(), realization: nil) }"
                    )
                ),
            ]
        }
    }

    public static func expansion(
        of _: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try DeclarationMacroEngine<
            ProgramMacroSpecification
        >.extensions(
            of: declaration,
            type: type,
            conformingTo: protocols,
            macroName: "Program",
            lexicalContext: context.lexicalContext
        )
    }
}

public struct ToolMacro:
    MemberMacro,
    ExtensionMacro
{
    public static func expansion(
        of attribute: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try DeclarationMacroEngine<
            ToolMacroSpecification
        >.members(
            of: declaration,
            macroName: "Tool",
            lexicalContext: context.lexicalContext
        ) { declarationContext in
            let identifier = try toolIdentifier(
                from: attribute,
                declarationName: declarationContext.name
            )
            let access = semanticMemberAccessPrefix(
                declarationContext
            )
            // Inside a domain (`extension SwiftLang.Tools`), the domain computes
            // the identifier: `swift_tool_build` once it has a primary name, the
            // authored string until then.
            let lexicalPath = declarationContext.lexicalPath
            let identifierExpression =
                lexicalPath.count >= 3 && lexicalPath[1] == "Tools"
                    ? "\(lexicalPath[0]).definition.toolIdentifier(\"\(identifier)\")"
                    : ".init(rawValue: \"\(identifier)\")"
            return [
                DeclSyntax(
                    stringLiteral:
                        "\(access)static let identifier: ToolIdentifier = \(identifierExpression)"
                ),
                DeclSyntax(
                    stringLiteral:
                        "\(access)static let definition: ToolDefinition = .init(identifier: Self.identifier, purpose: Self.purpose, risk: Self.risk)"
                ),
                catalogFactoryDeclaration(
                    in: declarationContext,
                    category: "Tools",
                    declaration: ".tool(Self.definition)",
                    installer: defaultConstructionInstaller(
                        for: declaration,
                        expression:
                            "{ sink in sink.install(Self()) }"
                    )
                ),
            ]
        }
    }

    public static func expansion(
        of _: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        try DeclarationMacroEngine<
            ToolMacroSpecification
        >.extensions(
            of: declaration,
            type: type,
            conformingTo: protocols,
            macroName: "Tool",
            lexicalContext: context.lexicalContext
        )
    }
}

private enum AgentMacroSpecification:
    DeclarationMacroSpecification
{
    static let supportedKinds: Set<DeclarationMacroKind> = [
        .struct,
        .enum,
    ]

    static let conformance: String? = "Agent"

    static func members(
        in context: DeclarationMacroContext
    ) throws -> [DeclSyntax] {
        let access = semanticMemberAccessPrefix(context)
        let identifier = domainIdentifierExpression(
            context,
            category: "Agents",
            method: "agentIdentifier"
        )

        return [
            DeclSyntax(
                stringLiteral:
                    "\(access)static let definition: AgentDefinition = .init(identifier: \(identifier), purpose: Self.purpose, instructions: Self.instructions, capabilities: Self.capabilities, modelSelection: Self.modelSelection, delegation: Self.delegation)"
            ),
            catalogFactoryDeclaration(
                in: context,
                category: "Agents",
                declaration: ".agent(Self.definition)",
                installer:
                    "{ sink in sink.install(Self.self) }"
            ),
        ]
    }
}

private enum InferenceMacroSpecification:
    DeclarationMacroSpecification
{
    static let supportedKinds: Set<DeclarationMacroKind> = [
        .struct,
        .enum,
    ]

    static let conformance: String? = "Inference"

    static func members(
        in context: DeclarationMacroContext
    ) throws -> [DeclSyntax] {
        let access = semanticMemberAccessPrefix(context)
        let identifier = domainIdentifierExpression(
            context,
            category: "Inferences",
            method: "inferenceIdentifier"
        )

        return [
            DeclSyntax(
                stringLiteral:
                    "\(access)static let definition: InferenceDefinition = .init(identifier: \(identifier), purpose: Self.purpose)"
            ),
            catalogFactoryDeclaration(
                in: context,
                category: "Inferences",
                declaration: ".inference(Self.definition)",
                installer: "{ sink in sink.install(Self.self) }"
            ),
        ]
    }
}

private enum DecisionInferenceMacroSpecification:
    DeclarationMacroSpecification
{
    static let supportedKinds =
        InferenceMacroSpecification.supportedKinds

    static let conformance: String? =
        "DecisionInference"

    static func members(
        in context: DeclarationMacroContext
    ) throws -> [DeclSyntax] {
        try InferenceMacroSpecification.members(
            in: context
        )
    }
}

private enum InferenceMacroKind {
    case generative
    case decision
}

private func inferenceMacroKind(
    from attribute: AttributeSyntax
) throws -> InferenceMacroKind {
    guard let arguments = attribute.arguments else {
        return .generative
    }

    guard case let .argumentList(argumentList) = arguments,
          argumentList.count == 1,
          let argument = argumentList.first,
          argument.label == nil,
          let member = argument.expression.as(
            MemberAccessExprSyntax.self
          ),
          member.base == nil
    else {
        throw MacroExpansionErrorMessage(
            "@Inference accepts zero arguments or one static kind: .generative or .decision."
        )
    }

    switch member.declName.baseName.text {
    case "generative":
        return .generative

    case "decision":
        return .decision

    default:
        throw MacroExpansionErrorMessage(
            "@Inference kind must be .generative or .decision."
        )
    }
}

private enum ProgramMacroSpecification:
    DeclarationMacroSpecification
{
    static let supportedKinds: Set<DeclarationMacroKind> = [
        .struct,
    ]

    static let conformance: String? = "Program"

    static func members(
        in context: DeclarationMacroContext
    ) throws -> [DeclSyntax] {
        let access = semanticMemberAccessPrefix(context)
        let identifier = domainIdentifierExpression(
            context,
            category: "Programs",
            method: "programIdentifier"
        )

        return [
            DeclSyntax(
                stringLiteral:
                    "\(access)static let definition: ProgramDefinition = .init(identifier: \(identifier), purpose: Self.purpose)"
            ),
            DeclSyntax(
                stringLiteral:
                    "\(access)typealias Site<InferenceType: Inference> = InferenceSite<\(context.name), InferenceType>"
            ),
        ]
    }
}

private enum ToolMacroSpecification:
    DeclarationMacroSpecification
{
    static let supportedKinds: Set<DeclarationMacroKind> = [
        .struct,
    ]

    static let conformance: String? = "Tool"

    static func members(
        in _: DeclarationMacroContext
    ) throws -> [DeclSyntax] {
        []
    }
}

func toolIdentifier(
    from attribute: AttributeSyntax,
    declarationName: String
) throws -> String {
    guard let arguments = attribute.arguments else {
        return semanticIdentifier(
            [declarationName]
        )
    }

    guard case let .argumentList(argumentList) = arguments,
          argumentList.count == 1,
          let argument = argumentList.first,
          argument.label == nil,
          let literal = argument.expression.as(
              StringLiteralExprSyntax.self
          ),
          literal.segments.count == 1,
          let segment = literal.segments.first?.as(
              StringSegmentSyntax.self
          )
    else {
        throw MacroExpansionErrorMessage(
            "@Tool accepts zero arguments or one static string identifier override."
        )
    }

    let identifier = segment.content.text

    guard !identifier.isEmpty else {
        throw MacroExpansionErrorMessage(
            "@Tool identifier override must not be empty."
        )
    }

    return identifier
}

func defaultConstructionInstaller(
    for declaration: some DeclGroupSyntax,
    expression: String
) -> String? {
    guard defaultConstructible(
        declaration
    ) else {
        return nil
    }

    return expression
}

func defaultConstructible(
    _ declaration: some DeclGroupSyntax
) -> Bool {
    guard let structure = declaration.as(
        StructDeclSyntax.self
    ) else {
        return false
    }

    let initializers = structure.memberBlock.members.compactMap {
        member in
        member.decl.as(
            InitializerDeclSyntax.self
        )
    }

    if !initializers.isEmpty {
        return initializers.contains {
            initializer in
            guard initializer.optionalMark == nil else {
                return false
            }

            let signature = initializer.signature.description

            guard
                !signature.contains("throws"),
                !signature.contains("rethrows"),
                !signature.contains("async")
            else {
                return false
            }

            return initializer.signature
                .parameterClause
                .parameters
                .allSatisfy { parameter in
                    parameter.defaultValue != nil
                }
        }
    }

    let hasInstanceStorage = structure.memberBlock.members.contains {
        member in
        guard let variable = member.decl.as(
            VariableDeclSyntax.self
        ) else {
            return false
        }

        let isTypeMember = variable.modifiers.contains {
            modifier in
            modifier.name.text == "static"
                || modifier.name.text == "class"
        }

        return !isTypeMember
    }

    return !hasInstanceStorage
}

func catalogFactoryDeclaration(
    in context: DeclarationMacroContext,
    category: String,
    declaration: String,
    installer: String? = nil
) -> DeclSyntax {
    let lexicalPath = context.lexicalPath

    let namespaceExpression: String

    if lexicalPath.count >= 3,
       lexicalPath[1] == category
    {
        let domainNamespace = Case.convert(
            lexicalPath[0],
            to: .snake
        )

        namespaceExpression =
            "\"\(domainNamespace)\""
    } else {
        namespaceExpression = "nil"
    }

    let installerExpression = installer
        ?? "nil"

    return DeclSyntax(
        stringLiteral:
            """
            #if objectFormat(MachO)
            @section("__DATA,__agentic")
            @used
            #elseif objectFormat(ELF)
            @section("agentic_catalog")
            @used
            #endif
            static let _agentic_catalog_factory: @convention(c) () -> UnsafeMutableRawPointer = {
                _agentic_catalog_entry(
                    namespace: \(namespaceExpression),
                    declaration: \(declaration),
                    installer: \(installerExpression)
                )
            }
            """
    )
}

func semanticMemberAccessPrefix(
    _ context: DeclarationMacroContext
) -> String {
    if context.access == "private" {
        return "fileprivate "
    }

    return context.accessPrefix
}

/// Inside a domain (`extension LoaLang.Programs { struct Run }`), the domain computes the
/// identifier, `loa_program_run`, as it does for tools; outside one, or while the domain
/// has no primary name, it is the lexical path (`loa_lang.programs.run`).
func domainIdentifierExpression(
    _ context: DeclarationMacroContext,
    category: String,
    method: String
) -> String {
    let path = context.lexicalPath
    let fallback = semanticIdentifier(path)
    guard path.count >= 3, path[1] == category else {
        return ".init(rawValue: \"\(fallback)\")"
    }
    let name = path[2...]
        .map { Case.convert($0, to: .snake) }
        .joined(separator: "_")
    return "\(path[0]).definition.\(method)(\"\(name)\", fallback: \"\(fallback)\")"
}

func semanticIdentifier(
    _ lexicalPath: [String]
) -> String {
    lexicalPath
        .map {
            Case.convert(
                $0,
                to: .snake
            )
        }
        .joined(separator: ".")
}
