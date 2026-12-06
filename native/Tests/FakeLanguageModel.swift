import Foundation
import XCTest

/// A scripted language model for tests (LocalModels.swift): each call takes the next step of its
/// script, which may call one of the session's tools first (as Apple's model does), then answers
/// with text or, for guided generation, JSON, checked against the schema as the real models check
/// theirs. Every call is recorded.
final class FakeLanguageModel: LocalLanguageModel, @unchecked Sendable {
    struct Step {
        var tool: (name: String, arguments: JSONValue)?
        var reply: Reply
        init(tool: (name: String, arguments: JSONValue)? = nil, _ reply: Reply) {
            self.tool = tool
            self.reply = reply
        }
    }
    enum Reply {
        case text(String)
        case json(JSONValue)
        case error(Error)
    }
    struct Call {
        var instructions: String
        var prompt: String
        var schema: ModelSchema?
        var options: ModelOptions
        var toolNames: [String]
        var toolOutput: String?
    }

    let id = "fake"
    var name = "Fake model"
    var availability = ModelAvailability.available
    var script: [Step]
    private(set) var calls: [Call] = []
    private(set) var sessions = 0

    init(_ script: [Step] = []) { self.script = script }

    func makeSession(instructions: String, tools: [any LocalModelTool]) -> any LocalModelSession {
        sessions += 1
        return Session(model: self, instructions: instructions, tools: tools)
    }

    fileprivate func take(_ prompt: String, schema: ModelSchema?, options: ModelOptions, instructions: String, tools: [any LocalModelTool]) async throws -> Reply {
        guard !script.isEmpty else {
            XCTFail("the fake model was asked more than its script says: \(prompt.prefix(80))")
            throw LocalModelError.stopped("unscripted")
        }
        let step = script.removeFirst()
        var output: String?
        if let call = step.tool {
            guard let tool = tools.first(where: { $0.name == call.name }) else { throw LocalModelError.unknownTool(call.name) }
            output = try await tool.call(arguments: call.arguments)
        }
        calls.append(Call(instructions: instructions, prompt: prompt, schema: schema, options: options, toolNames: tools.map(\.name), toolOutput: output))
        if case .error(let error) = step.reply { throw error }
        return step.reply
    }

    final class Session: LocalModelSession {
        let model: FakeLanguageModel
        let instructions: String
        let tools: [any LocalModelTool]

        init(model: FakeLanguageModel, instructions: String, tools: [any LocalModelTool]) {
            self.model = model
            self.instructions = instructions
            self.tools = tools
        }

        func respond(to prompt: String, options: ModelOptions) async throws -> String {
            switch try await model.take(prompt, schema: nil, options: options, instructions: instructions, tools: tools) {
            case .text(let text): return text
            case .json(let value): return value.jsonString
            case .error(let error): throw error
            }
        }

        func streamResponse(to prompt: String, options: ModelOptions) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                Task {
                    do {
                        let text = try await self.respond(to: prompt, options: options)
                        var words: [Substring] = []
                        for word in text.split(separator: " ") {
                            words.append(word)
                            continuation.yield(words.joined(separator: " "))
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
            }
        }

        func respond(to prompt: String, schema: ModelSchema, options: ModelOptions) async throws -> JSONValue {
            switch try await model.take(prompt, schema: schema, options: options, instructions: instructions, tools: tools) {
            case .json(let value):
                let problems = schema.problems(value)
                guard problems.isEmpty else { throw LocalModelError.schemaMismatch(problems) }
                return value
            case .text(let text): throw LocalModelError.schemaMismatch(["not JSON: \(text)"])
            case .error(let error): throw error
            }
        }
    }
}

/// Search results given by query (or "*" for any), for the retrieval tool's tests.
struct FakeAskSearch: AskSearching {
    var hits: [String: [AskHit]]
    func search(_ query: String) async -> [AskHit] { hits[query] ?? hits["*"] ?? [] }
}

extension AskHit {
    static func note(_ uid: String, _ heading: String, _ text: String) -> AskHit {
        AskHit(target: .note(uid), kind: "Note", heading: heading, detail: "1 Oct 2026", text: text)
    }
}
