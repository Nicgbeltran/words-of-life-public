import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model (Foundation Models) behind LocalLanguageModel: macOS 26 and iPadOS 26,
/// with Apple Intelligence on (System Settings › Apple Intelligence & Siri). Checked when it's
/// used, since the app still runs on macOS 14 and iPadOS 18. Mark reading's spelling clean-up
/// (MarkReading.swift) has used this model since decision 89; it now asks through here.
struct AppleLanguageModel: LocalLanguageModel {
    var id: String { "apple" }
    var name: String { "Apple Intelligence" }

    var availability: ModelAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .unavailable("Apple Intelligence doesn’t run on this \(Device.kind)")
                case .appleIntelligenceNotEnabled: return .unavailable("Apple Intelligence is off (turn it on in Settings › Apple Intelligence & Siri)")
                case .modelNotReady: return .unavailable("Apple Intelligence’s model is still downloading; try again later")
                @unknown default: return .unavailable("Apple Intelligence isn’t available on this \(Device.kind)")
                }
            }
        }
        #endif
        return .unavailable("Apple Intelligence needs macOS 26 or iPadOS 26")
    }

    func makeSession(instructions: String, tools: [any LocalModelTool]) -> any LocalModelSession {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) { return AppleModelSession(instructions: instructions, tools: tools) }
        #endif
        return UnavailableSession(reason: availability.reason ?? "Apple Intelligence isn’t available")
    }
}

/// A session that can only say why there's no model.
final class UnavailableSession: LocalModelSession {
    let reason: String
    init(reason: String) { self.reason = reason }

    func respond(to prompt: String, options: ModelOptions) async throws -> String { throw LocalModelError.unavailable(reason) }
    func streamResponse(to prompt: String, options: ModelOptions) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish(throwing: LocalModelError.unavailable(reason)) }
    }
    func respond(to prompt: String, schema: ModelSchema, options: ModelOptions) async throws -> JSONValue {
        throw LocalModelError.unavailable(reason)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
final class AppleModelSession: LocalModelSession {
    private let session: LanguageModelSession

    init(instructions: String, tools: [any LocalModelTool]) {
        session = LanguageModelSession(tools: tools.map(AppleTool.init), instructions: instructions)
    }

    func respond(to prompt: String, options: ModelOptions) async throws -> String {
        do { return try await session.respond(to: prompt, options: options.apple).content }
        catch { throw Self.translated(error) }
    }

    func streamResponse(to prompt: String, options: ModelOptions) -> AsyncThrowingStream<String, Error> {
        let session = session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await snapshot in session.streamResponse(to: prompt, options: options.apple) { continuation.yield(snapshot.content) }
                    continuation.finish()
                } catch { continuation.finish(throwing: Self.translated(error)) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func respond(to prompt: String, schema: ModelSchema, options: ModelOptions) async throws -> JSONValue {
        let generated: GeneratedContent
        do { generated = try await session.respond(to: prompt, schema: try schema.appleSchema(), options: options.apple).content }
        catch { throw Self.translated(error) }
        let value = try JSONValue(json: generated.jsonString)
        let problems = schema.problems(value)
        guard problems.isEmpty else { throw LocalModelError.schemaMismatch(problems) }
        return value
    }

    static func translated(_ error: Error) -> Error {
        if let error = error as? LanguageModelSession.GenerationError {
            if case .exceededContextWindowSize = error { return LocalModelError.exceededContext }
            if case .decodingFailure = error { return LocalModelError.unreadable(error.localizedDescription) }
            return LocalModelError.stopped(error.localizedDescription)
        }
        return error
    }
}

/// A LocalModelTool as Foundation Models calls it: its arguments arrive as GeneratedContent.
@available(macOS 26.0, iOS 26.0, *)
struct AppleTool: Tool {
    let tool: any LocalModelTool
    let parameters: GenerationSchema

    init(_ tool: any LocalModelTool) {
        self.tool = tool
        // A tool's parameters are an object schema; an empty object if it can't be built.
        parameters = (try? tool.parameters.appleSchema())
            ?? (try! GenerationSchema(root: DynamicGenerationSchema(name: tool.name + "Arguments", properties: []), dependencies: []))
    }

    var name: String { tool.name }
    var description: String { tool.description }

    func call(arguments: GeneratedContent) async throws -> String {
        try await tool.call(arguments: JSONValue(json: arguments.jsonString))
    }
}

@available(macOS 26.0, iOS 26.0, *)
extension ModelOptions {
    var apple: GenerationOptions { GenerationOptions(temperature: temperature, maximumResponseTokens: maximumTokens) }
}

@available(macOS 26.0, iOS 26.0, *)
extension ModelSchema {
    /// Foundation Models' schema for guided generation.
    func appleSchema() throws -> GenerationSchema {
        try GenerationSchema(root: dynamic, dependencies: [])
    }

    var dynamic: DynamicGenerationSchema {
        switch self {
        case .string: DynamicGenerationSchema(type: String.self)
        case .integer: DynamicGenerationSchema(type: Int.self)
        case .number: DynamicGenerationSchema(type: Double.self)
        case .boolean: DynamicGenerationSchema(type: Bool.self)
        case .choice(let name, let values, let description): DynamicGenerationSchema(name: name, description: description, anyOf: values)
        case .array(let item, _, let minimum, let maximum):
            DynamicGenerationSchema(arrayOf: item.dynamic, minimumElements: minimum, maximumElements: maximum)
        case .object(let name, let description, let properties):
            DynamicGenerationSchema(name: name, description: description, properties: properties.map {
                DynamicGenerationSchema.Property(name: $0.name, description: $0.description ?? $0.schema.description,
                                                 schema: $0.schema.dynamic, isOptional: $0.isOptional)
            })
        case .anyOf(let name, let choices, let description):
            DynamicGenerationSchema(name: name, description: description, anyOf: choices.map(\.dynamic))
        }
    }
}
#endif
