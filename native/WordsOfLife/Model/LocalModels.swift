import Foundation

/// The app's language models behind one API, shaped like Foundation Models' session
/// (docs/native-plan.md decision 91): a model makes sessions, and a session responds with text,
/// streams it, generates JSON to a schema (guided generation) and calls the tools it's given.
/// Two models stand behind it, both on this device, so nothing leaves it:
/// - Apple's on-device model (AppleLanguageModel.swift), on macOS 26 and iPadOS 26 with Apple
///   Intelligence on, checked when it's used;
/// - a GGUF chat model run by llama.cpp (LlamaLanguageModel.swift), the framework search by
///   meaning already links (Packages/Llama).
/// Tests give a fake. Search by meaning's vectors aren't a session's work (Foundation Models has
/// no embeddings), so they stay with EmbeddingModel (LlamaEmbedder.swift), unchanged.
///
/// Hugging Face's AnyLanguageModel puts llama.cpp behind Foundation Models' API too, but its llama
/// backend (mattt/llama.swift) brings llama.cpp in through SwiftPM's `binaryTarget(url:)`, which
/// hangs in this Mac's agent shell, and as a second `llama.framework` (b10549) beside the pinned
/// b10456 one, whose iOS simulator slice later builds dropped. Its macros pull swift-syntax in as
/// well. So this is a thin adapter of the app's own.
protocol LocalLanguageModel: Sendable {
    /// "apple", "llama".
    var id: String { get }
    /// For the person: "Apple Intelligence", "qwen3.5 9B (llama.cpp)".
    var name: String { get }
    var availability: ModelAvailability { get }
    /// A conversation with the model: its instructions (the system prompt) and the tools it may call.
    func makeSession(instructions: String, tools: [any LocalModelTool]) -> any LocalModelSession
}

/// One conversation, as LanguageModelSession: each call adds a turn, and the model sees the turns before.
protocol LocalModelSession: AnyObject {
    func respond(to prompt: String, options: ModelOptions) async throws -> String
    /// The response as it's written: each element is the whole response so far (as Foundation
    /// Models' snapshots are), the last one the response.
    func streamResponse(to prompt: String, options: ModelOptions) -> AsyncThrowingStream<String, Error>
    /// Guided generation: JSON that fits the schema, checked against it before it's returned.
    func respond(to prompt: String, schema: ModelSchema, options: ModelOptions) async throws -> JSONValue
}

extension LocalModelSession {
    func respond(to prompt: String) async throws -> String { try await respond(to: prompt, options: ModelOptions()) }

    /// Guided generation into a Decodable type whose fields are the schema's.
    func respond<T: Decodable>(to prompt: String, schema: ModelSchema, generating type: T.Type, options: ModelOptions = ModelOptions()) async throws -> T {
        try await respond(to: prompt, schema: schema, options: options).decode(type)
    }
}

/// A tool a session may call (Foundation Models' Tool): a name and description the model reads,
/// its arguments' schema, and what it returns as text.
protocol LocalModelTool: Sendable {
    var name: String { get }
    var description: String { get }
    /// An object schema.
    var parameters: ModelSchema { get }
    func call(arguments: JSONValue) async throws -> String
}

enum ModelAvailability: Equatable, Sendable {
    case available
    case unavailable(String)

    var isAvailable: Bool { self == .available }
    var reason: String? {
        if case .unavailable(let why) = self { return why }
        return nil
    }
}

/// GenerationOptions' two that both models take.
struct ModelOptions: Equatable, Sendable {
    /// Nil: the model's own; 0 always takes the likeliest word.
    var temperature: Double?
    var maximumTokens: Int?

    init(temperature: Double? = nil, maximumTokens: Int? = nil) {
        self.temperature = temperature
        self.maximumTokens = maximumTokens
    }
}

enum LocalModelError: LocalizedError, Equatable {
    case unavailable(String)
    /// Guided generation's JSON didn't fit its schema (llama.cpp's grammar should prevent it).
    case schemaMismatch([String])
    case unknownTool(String)
    case exceededContext
    /// The model wrote what its guided generation couldn't read back (Apple's decodingFailure).
    case unreadable(String)
    case stopped(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let why): why
        case .schemaMismatch(let problems): "The model’s answer didn’t have the expected shape (\(problems.prefix(3).joined(separator: "; ")))"
        case .unknownTool(let name): "The model asked for a tool it doesn’t have (\(name))"
        case .exceededContext: "That’s more than the model can read at once"
        case .unreadable(let why): why
        case .stopped(let why): why
        }
    }
}

/// Which model a feature uses, as Settings › Labs chooses it on this device.
enum LocalModels {
    enum Choice: String, CaseIterable, Identifiable, Sendable {
        case automatic, apple, llama
        var id: String { rawValue }
        var label: String {
            switch self {
            case .automatic: "Automatic (llama.cpp if here, else Apple)"
            case .apple: "Apple Intelligence"
            case .llama: "llama.cpp"
            }
        }
    }

    static func model(for choice: Choice) -> any LocalLanguageModel {
        switch choice {
        case .apple: return AppleLanguageModel()
        case .llama: return LlamaLanguageModel.onThisDevice()
        case .automatic: return automatic(llama: LlamaLanguageModel.onThisDevice(), apple: AppleLanguageModel())
        }
    }

    /// Automatic: a llama.cpp chat model when this device has one (the Mac, when Ollama has
    /// qwen3.5 9B or Gemma 4), else Apple's model (the iPad), which says why when it's off too.
    /// On made-up notes (AskMyNotesProbeTests, 2026-10-15) qwen3.5 9B answered in its own words
    /// and kept who each note was about ("You are praying for Sam about his new job"), where
    /// Apple's mostly copied the notes out; both said when the notes didn't answer.
    static func automatic(llama: any LocalLanguageModel, apple: any LocalLanguageModel) -> any LocalLanguageModel {
        llama.availability.isAvailable ? llama : apple
    }
}

// MARK: Guided generation's schema

/// The shape guided generation fills in: Foundation Models' DynamicGenerationSchema for Apple's
/// model, a GBNF grammar for llama.cpp's, and JSON Schema to describe it in a prompt. Objects
/// generate their properties in the order given.
indirect enum ModelSchema: Equatable, Sendable {
    case string(description: String? = nil)
    case integer(description: String? = nil)
    case number(description: String? = nil)
    case boolean(description: String? = nil)
    /// One of these strings.
    case choice(name: String, values: [String], description: String? = nil)
    case array(of: ModelSchema, description: String? = nil, minimum: Int? = nil, maximum: Int? = nil)
    case object(name: String, description: String? = nil, properties: [Property])
    /// Any one of these (each usually an object).
    case anyOf(name: String, [ModelSchema], description: String? = nil)

    struct Property: Equatable, Sendable {
        var name: String
        var description: String?
        var schema: ModelSchema
        /// May be null (the grammar still writes the key).
        var isOptional = false

        init(name: String, description: String? = nil, schema: ModelSchema, isOptional: Bool = false) {
            self.name = name
            self.description = description
            self.schema = schema
            self.isOptional = isOptional
        }
    }

    var description: String? {
        switch self {
        case .string(let d), .integer(let d), .number(let d), .boolean(let d): d
        case .choice(_, _, let d), .array(_, let d, _, _), .object(_, let d, _), .anyOf(_, _, let d): d
        }
    }

    /// Standard JSON Schema, for a prompt and for checking the shape in tests.
    var jsonSchema: JSONValue {
        var out: [String: JSONValue] = [:]
        switch self {
        case .string: out["type"] = "string"
        case .integer: out["type"] = "integer"
        case .number: out["type"] = "number"
        case .boolean: out["type"] = "boolean"
        case .choice(_, let values, _):
            out["type"] = "string"
            out["enum"] = .array(values.map(JSONValue.string))
        case .array(let item, _, let minimum, let maximum):
            out["type"] = "array"
            out["items"] = item.jsonSchema
            if let minimum { out["minItems"] = .number(Double(minimum)) }
            if let maximum { out["maxItems"] = .number(Double(maximum)) }
        case .object(let name, _, let properties):
            out["type"] = "object"
            out["title"] = .string(name)
            var props: [String: JSONValue] = [:]
            for p in properties {
                var schema = p.schema.jsonSchema
                if let d = p.description, case .object(var fields) = schema {
                    fields["description"] = .string(d)
                    schema = .object(fields)
                }
                props[p.name] = schema
            }
            out["properties"] = .object(props)
            out["required"] = .array(properties.filter { !$0.isOptional }.map { .string($0.name) })
            out["additionalProperties"] = false
        case .anyOf(let name, let choices, _):
            out["title"] = .string(name)
            out["anyOf"] = .array(choices.map(\.jsonSchema))
        }
        if let d = description { out["description"] = .string(d) }
        return .object(out)
    }

    /// What's wrong with a value for this schema, by its path ("$.sources[2]: …"); none when it fits.
    func problems(_ value: JSONValue, at path: String = "$") -> [String] {
        switch (self, value) {
        case (.string, .string), (.number, .number), (.boolean, .bool): return []
        case (.integer, .number(let n)):
            return n == n.rounded() ? [] : ["\(path): \(n) isn’t a whole number"]
        case (.choice(_, let values, _), .string(let s)):
            return values.contains(s) ? [] : ["\(path): “\(s)” isn’t one of \(values.joined(separator: ", "))"]
        case (.array(let item, _, let minimum, let maximum), .array(let items)):
            var out: [String] = []
            if let minimum, items.count < minimum { out.append("\(path): \(items.count) items, fewer than \(minimum)") }
            if let maximum, items.count > maximum { out.append("\(path): \(items.count) items, more than \(maximum)") }
            for (i, v) in items.enumerated() { out += item.problems(v, at: "\(path)[\(i)]") }
            return out
        case (.object(_, _, let properties), .object(let fields)):
            var out: [String] = []
            for p in properties {
                switch fields[p.name] {
                case nil, .null?: if !p.isOptional { out.append("\(path).\(p.name): missing") }
                case let v?: out += p.schema.problems(v, at: "\(path).\(p.name)")
                }
            }
            let known = Set(properties.map(\.name))
            for key in fields.keys.sorted() where !known.contains(key) { out.append("\(path).\(key): not in the schema") }
            return out
        case (.anyOf(_, let choices, _), _):
            let each = choices.map { $0.problems(value, at: path) }
            return each.contains(where: \.isEmpty) ? [] : ["\(path): fits none of its \(choices.count) shapes"] + (each.first ?? [])
        default:
            return ["\(path): expected \(kindName), got \(value.kindName)"]
        }
    }

    private var kindName: String {
        switch self {
        case .string, .choice: "a string"
        case .integer: "a whole number"
        case .number: "a number"
        case .boolean: "true or false"
        case .array: "a list"
        case .object(let name, _, _): "an object (\(name))"
        case .anyOf(let name, _, _): name
        }
    }

    /// A GBNF grammar (llama.cpp's grammars/README.md) that only JSON of this shape can follow,
    /// with the start rule `root`.
    var grammar: String {
        var rules = GrammarRules()
        let root = rules.rule(for: self)
        rules.add("root ::= \(root)")
        return rules.text
    }
}

/// Builds a schema's GBNF rules, each named once.
private struct GrammarRules {
    private var lines: [String] = []
    private var names: Set<String> = []
    private var count = 0

    static let primitives = [
        // Whitespace is bounded, so a model can't fill its answer with it.
        #"ws ::= [ \t\n]{0,8}"#,
        #"string ::= "\"" ( [^"\\\x7F\x00-\x1F] | "\\" ( ["\\/bfnrt] | "u" [0-9a-fA-F]{4} ) )* "\"""#,
        #"integer ::= "-"? ( [0-9] | [1-9] [0-9]{1,15} )"#,
        #"number ::= "-"? ( [0-9] | [1-9] [0-9]{1,15} ) ( "." [0-9]{1,16} )?"#,
        #"boolean ::= "true" | "false""#,
        #"null ::= "null""#,
    ]

    var text: String { (Self.primitives + lines).joined(separator: "\n") + "\n" }

    mutating func add(_ line: String) { lines.append(line) }

    private mutating func named(_ hint: String) -> String {
        count += 1
        let base = hint.lowercased().filter { $0.isLetter || $0.isNumber }
        return "r\(count)-" + (base.isEmpty ? "x" : String(base.prefix(24)))
    }

    /// A GBNF literal for exactly these characters.
    static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// The JSON text of a string, as a GBNF literal.
    static func jsonString(_ text: String) -> String {
        literal(JSONValue.string(text).jsonString)
    }

    mutating func rule(for schema: ModelSchema) -> String {
        switch schema {
        case .string: return "string"
        case .integer: return "integer"
        case .number: return "number"
        case .boolean: return "boolean"
        case .choice(let name, let values, _):
            let id = named(name)
            add("\(id) ::= " + values.map(Self.jsonString).joined(separator: " | "))
            return id
        case .array(let item, _, let minimum, let maximum):
            let element = self.rule(for: item)
            let id = named("list")
            let low = max(0, minimum ?? 0)
            let more = #"( "," ws \#(element) )"#
            var body: String
            if low == 0 {
                let rest = maximum.map { $0 <= 1 ? "" : " \(more){0,\($0 - 1)}" } ?? " \(more)*"
                body = maximum == 0 ? "" : "( \(element)\(rest) )?"
            } else {
                body = element + (low > 1 ? " \(more){\(low - 1)}" : "")
                if let maximum { if maximum > low { body += " \(more){0,\(maximum - low)}" } } else { body += " \(more)*" }
            }
            add(#"\#(id) ::= "[" ws \#(body) ws "]""#)
            return id
        case .object(let name, _, let properties):
            let id = named(name)
            let fields = properties.map { p -> String in
                var value = self.rule(for: p.schema)
                if p.isOptional { value = "( \(value) | null )" }
                return #"\#(Self.literal(JSONValue.string(p.name).jsonString)) ws ":" ws \#(value)"#
            }
            add(#"\#(id) ::= "{" ws \#(fields.joined(separator: #" "," ws "#)) ws "}""#)
            return id
        case .anyOf(let name, let choices, _):
            let parts = choices.map { self.rule(for: $0) }
            let id = named(name)
            add("\(id) ::= " + parts.joined(separator: " | "))
            return id
        }
    }
}

// MARK: JSON

/// A JSON value: guided generation's result and a tool's arguments.
enum JSONValue: Equatable, Sendable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(stringLiteral value: String) { self = .string(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }

    init(json text: String) throws {
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
        self = try Self(any: object)
    }

    private init(any: Any) throws {
        switch any {
        case is NSNull: self = .null
        case let n as NSNumber:
            self = CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(try a.map(Self.init(any:)))
        case let d as [String: Any]: self = .object(try d.mapValues(Self.init(any:)))
        default: throw LocalModelError.schemaMismatch(["not JSON"])
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var intValue: Int? {
        if case .number(let n) = self, n == n.rounded(), abs(n) < 1e15 { return Int(n) }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    var kindName: String {
        switch self {
        case .null: "null"
        case .bool: "true or false"
        case .number: "a number"
        case .string: "a string"
        case .array: "a list"
        case .object: "an object"
        }
    }

    /// Compact JSON, keys sorted, whole numbers without a decimal point.
    var jsonString: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
            return n.isFinite ? String(n) : "null"
        case .string(let s):
            var out = "\""
            for scalar in s.unicodeScalars {
                switch scalar {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\r": out += "\\r"
                case "\t": out += "\\t"
                case let c where c.value < 0x20: out += String(format: "\\u%04x", c.value)
                default: out.unicodeScalars.append(scalar)
                }
            }
            return out + "\""
        case .array(let items): return "[" + items.map(\.jsonString).joined(separator: ",") + "]"
        case .object(let fields):
            return "{" + fields.keys.sorted().map { JSONValue.string($0).jsonString + ":" + fields[$0]!.jsonString }.joined(separator: ",") + "}"
        }
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: Data(jsonString.utf8))
    }
}
