/// A kind-qualified identity. This value does not establish installation,
/// enablement, exposure, or an executable implementation.
public enum CapabilityReference: Sendable, Codable, Hashable {
    case tool(ToolIdentifier)
    case program(ProgramIdentifier)
    case inference(InferenceIdentifier)
    case agent(AgentIdentifier)
}

/// A reference is one key naming its kind: `{"tool":"io_tool_find"}`.
extension CapabilityReference {
    private enum Kind: String, CodingKey {
        case tool, program, inference, agent
    }

    /// Session logs written before the named form: `{"tool":{"_0":"io_tool_find"}}`.
    private enum Positional: String, CodingKey {
        case _0
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Kind.self)
        guard let kind = container.allKeys.first, container.allKeys.count == 1 else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "A capability reference is one key: tool, program, inference or agent.")
            )
        }
        let raw: String
        if let named = try? container.decode(String.self, forKey: kind) {
            raw = named
        } else {
            raw = try container.nestedContainer(keyedBy: Positional.self, forKey: kind).decode(String.self, forKey: ._0)
        }
        switch kind {
        case .tool: self = .tool(ToolIdentifier(rawValue: raw))
        case .program: self = .program(ProgramIdentifier(rawValue: raw))
        case .inference: self = .inference(InferenceIdentifier(rawValue: raw))
        case .agent: self = .agent(AgentIdentifier(rawValue: raw))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Kind.self)
        switch self {
        case .tool(let identifier): try container.encode(identifier.rawValue, forKey: .tool)
        case .program(let identifier): try container.encode(identifier.rawValue, forKey: .program)
        case .inference(let identifier): try container.encode(identifier.rawValue, forKey: .inference)
        case .agent(let identifier): try container.encode(identifier.rawValue, forKey: .agent)
        }
    }
}

public extension Tool {
    static var reference: CapabilityReference {
        .tool(definition.identifier)
    }
}

public extension Program {
    static var reference: CapabilityReference {
        .program(definition.identifier)
    }
}

public extension Inference {
    static var reference: CapabilityReference {
        .inference(definition.identifier)
    }
}

public extension Agent {
    static var reference: CapabilityReference {
        .agent(definition.identifier)
    }
}
