import Agentic
import Macros
import Primitives
import Schema
import Surface

public extension Standard.Tools {
    @Tool
    struct ClarifyWithUser: Tool {
        @JSONSchema
        public struct Input: HashableSource {
            /// Question or instruction shown to the user.
            public let prompt: String

            /// Optional explanation of why user input is needed.
            public let reason: String?

            /// Whether the user must answer or may skip the request.
            public let requirement: SurfaceQuestion.Requirement?

            /// The semantic input shape the user should answer: `kind` is `text`, `choice`, `confirmation` or `form`, with its configuration under the same-named key. A choice lists `options` (each `id`, `label`, `value`, and an optional `preview`: `{"format":"preformatted"|"code"|"diff"|"prose","text":...}` shown while the option is current, for comparing layouts, code or changes) and sets `rule` to `one` (exactly one option, or a custom value when `allowsCustomValue`) or `many` (between `minimum` and `maximum` options); `defaults` holds initially selected option ids. The user's choice comes back as `{"kind":"choice","choice":{"selected":[ids],"custom":value?}}`. `presentation.preferredControl` only controls rendering.
            public let input: SurfaceQuestion

            /// Optional rendering hints. Presentation controls such as `text_field` are not valid `input.kind` values.
            public let presentation: SurfaceQuestion.Presentation?

            /// Additional application-defined metadata.
            public let metadata: [String: String]

            public init(
                prompt: String,
                reason: String? = nil,
                requirement: SurfaceQuestion.Requirement? = nil,
                input: SurfaceQuestion = .text(
                    .init()
                ),
                presentation: SurfaceQuestion.Presentation? = nil,
                metadata: [String: String] = [:]
            ) {
                self.prompt = prompt
                self.reason = reason
                self.requirement = requirement
                self.input = input
                self.presentation = presentation
                self.metadata = metadata
            }

            public func request() throws -> UserInputRequest {
                try UserInputRequest(
                    .init(
                        prompt: prompt,
                        reason: reason,
                        requirement: requirement,
                        input: input,
                        presentation: presentation,
                        metadata: metadata
                    )
                )
            }
        }

        @JSONSchema
        public struct Output: HashableResult {
            public let kind: String
            public let request: UserInputRequest

            public init(
                kind: String = "pending_user_input",
                request: UserInputRequest
            ) {
                self.kind = kind
                self.request = request
            }
        }

        public static let purpose =
            "Suspend the current agent run and ask the user for missing information needed to continue."

        public static let risk: ActionRisk = .observe



        public init() {}

        public func preflight(
            _ input: Input,
            in _: CapabilityContext
        ) async throws -> ToolPreflight {
            let request = try input.request()

            return .init(
                tool: Self.definition.identifier,
                risk: Self.definition.risk,
                summary: request.prompt,
                estimates: .init(bytes: 0),
                sideEffects: [
                    "suspends the current agent run",
                    "waits for typed user input before continuing",
                ]
            )
        }

        public func call(
            _ input: Input,
            in _: CapabilityContext
        ) async throws -> Output {
            .init(
                request: try input.request()
            )
        }
    }
}
