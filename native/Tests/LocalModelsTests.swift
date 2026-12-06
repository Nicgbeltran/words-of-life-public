import Foundation
import XCTest
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The app's model API (LocalModels.swift): its schema for guided generation, JSON, the llama.cpp
/// session's tool calls and guided generation (with a stand-in for llama.cpp), Apple's bridge,
/// mark reading's clean-up through it, and the real models on this Mac when they're here.
final class LocalModelsTests: XCTestCase {
    let answerShape = AskMyNotes.schema

    // MARK: Schema

    /// Ask my notes' answer as JSON Schema: found, then sentences each with its sources (one at
    /// least), all required, nothing else.
    func testTheAnswerSchemaIsTheShapeAskReads() throws {
        let schema = answerShape.jsonSchema
        XCTAssertEqual(schema["type"], "object")
        XCTAssertEqual(schema["title"], "AnswerFromNotes")
        XCTAssertEqual(schema["required"], .array(["found", "sentences"]))
        XCTAssertEqual(schema["additionalProperties"], false)
        XCTAssertEqual(schema["properties"]?["found"]?["type"], "boolean")
        let sentences = try XCTUnwrap(schema["properties"]?["sentences"])
        XCTAssertEqual(sentences["type"], "array")
        XCTAssertEqual(sentences["maxItems"], 6)
        let sentence = try XCTUnwrap(sentences["items"])
        XCTAssertEqual(sentence["required"], .array(["text", "sources"]))
        XCTAssertEqual(sentence["properties"]?["text"]?["type"], "string")
        XCTAssertEqual(sentence["properties"]?["sources"]?["items"]?["type"], "integer")
        XCTAssertEqual(sentence["properties"]?["sources"]?["minItems"], 1, "a sentence can't be uncited")
        XCTAssertEqual(sentence["properties"]?["sources"]?["maxItems"], 4)
        // The order the model writes them in: whether the sources answer it, first.
        guard case .object(_, _, let properties) = answerShape else { return XCTFail("an object") }
        XCTAssertEqual(properties.map(\.name), ["found", "sentences"])
    }

    func testProblemsNameWhatDoesNotFit() throws {
        func problems(_ json: String) throws -> [String] { answerShape.problems(try JSONValue(json: json)) }
        XCTAssertEqual(try problems(#"{"found":true,"sentences":[{"text":"You wrote it.","sources":[1]}]}"#), [])
        XCTAssertEqual(try problems(#"{"found":"yes","sentences":[]}"#), ["$.found: expected true or false, got a string"])
        XCTAssertEqual(try problems(#"{"found":true,"sentences":[{"text":"x","sources":[]}]}"#), ["$.sentences[0].sources: 0 items, fewer than 1"])
        XCTAssertEqual(try problems(#"{"found":true,"sentences":[{"sources":[1.5]}]}"#),
                       ["$.sentences[0].text: missing", "$.sentences[0].sources[0]: 1.5 isn’t a whole number"])
        XCTAssertEqual(try problems(#"{"found":false,"sentences":[],"note":"hi"}"#), ["$.note: not in the schema"])
        XCTAssertEqual(answerShape.problems(.array([])), ["$: expected an object (AnswerFromNotes), got a list"])
        let seven = JSONValue.array(Array(repeating: .object(["text": "x", "sources": .array([1])]), count: 7))
        XCTAssertEqual(answerShape.problems(.object(["found": true, "sentences": seven])), ["$.sentences: 7 items, more than 6"])
        let choice = ModelSchema.choice(name: "YesNo", values: ["yes", "no"])
        XCTAssertEqual(choice.problems("maybe"), ["$: “maybe” isn’t one of yes, no"])
        let optional = ModelSchema.object(name: "O", properties: [.init(name: "a", schema: .string(), isOptional: true)])
        XCTAssertEqual(optional.problems(.object([:])), [])
        XCTAssertEqual(optional.problems(.object(["a": .null])), [])
        let either = ModelSchema.anyOf(name: "Either", [.string(), .boolean()])
        XCTAssertEqual(either.problems(true), [])
        XCTAssertFalse(either.problems(3).isEmpty)
    }

    /// The grammar llama.cpp follows for the answer: a start rule, each object's keys in order, the
    /// lists' bounds, and the JSON pieces it's built from (llama.cpp itself checks the grammar in the
    /// real test below).
    func testTheGrammarFollowsTheSchema() {
        let grammar = answerShape.grammar
        let rules = grammar.split(separator: "\n").map(String.init)
        XCTAssertEqual(rules.filter { $0.hasPrefix("root ::= ") }.count, 1)
        for primitive in ["ws ::=", "string ::=", "integer ::=", "boolean ::="] {
            XCTAssertTrue(rules.contains { $0.hasPrefix(primitive) }, primitive)
        }
        func keysInOrder(_ rule: String, _ keys: [String]) {
            let line = rules.first { $0.contains(rule + " ::=") } ?? ""
            let places = keys.map { line.range(of: #""\""# + $0 + #"\"""#)?.lowerBound }
            XCTAssertFalse(places.contains(nil), "every key is in \(rule): \(line)")
            XCTAssertTrue(places.compactMap { $0 }.sorted() == places.compactMap { $0 }, "in the schema's order: \(line)")
        }
        keysInOrder("answerfromnotes", ["found", "sentences"])
        keysInOrder("citedsentence", ["text", "sources"])
        // One to four sources a sentence; up to six sentences.
        XCTAssertTrue(rules.contains { $0.contains(#"integer ( "," ws integer ){0,3}"#) }, grammar)
        XCTAssertTrue(rules.contains { $0.contains("){0,5} )?") && $0.contains("citedsentence )") }, grammar)
        // Choices are their JSON strings, and every rule used is defined.
        let step = ModelSchema.choice(name: "Tool", values: ["searchMyNotes", "answer"]).grammar
        XCTAssertTrue(step.contains(#""\"searchMyNotes\"" | "\"answer\"""#), step)
        let defined = Set(rules.compactMap { $0.components(separatedBy: " ::= ").first })
        let used = Set(grammar.matches(of: #/\br\d+-[a-z0-9]+\b/#).map { String($0.output) })
        XCTAssertTrue(used.isSubset(of: defined), "undefined rules: \(used.subtracting(defined))")
    }

    // MARK: JSON

    func testJSONValuesReadAndWrite() throws {
        let value = try JSONValue(json: #"{"b":true,"n":3,"x":2.5,"s":"a \"q\"\nline","list":[1,null,"x"]}"#)
        XCTAssertEqual(value["b"], true)
        XCTAssertEqual(value["n"]?.intValue, 3)
        XCTAssertNil(value["x"]?.intValue)
        XCTAssertEqual(value["s"]?.stringValue, "a \"q\"\nline")
        XCTAssertEqual(value.jsonString, #"{"b":true,"list":[1,null,"x"],"n":3,"s":"a \"q\"\nline","x":2.5}"#)
        XCTAssertEqual(try JSONValue(json: value.jsonString), value, "written JSON reads back the same")
        XCTAssertEqual(try JSONValue(json: "1"), .number(1), "true and 1 are told apart")
        XCTAssertEqual(try JSONValue(json: "true"), .bool(true))
        struct Answer: Decodable { var found: Bool; var answer: String; var sources: [Int] }
        let decoded = try JSONValue.object(["found": true, "answer": "Yes [2].", "sources": .array([2])]).decode(Answer.self)
        XCTAssertEqual(decoded.sources, [2])
        XCTAssertEqual(decoded.answer, "Yes [2].")
    }

    // MARK: llama.cpp's session, with a stand-in for llama.cpp

    /// A stand-in for the runner that answers in turn and keeps what it was given.
    final class Runner: @unchecked Sendable {
        var replies: [String]
        var seen: [(turns: [ChatTurn], grammar: String?, options: ModelOptions)] = []
        init(_ replies: [String]) { self.replies = replies }
        var generate: LlamaModelSession.Generate {
            { turns, grammar, options, partial in
                self.seen.append((turns, grammar, options))
                let reply = self.replies.removeFirst()
                if let partial {
                    var so = ""
                    for word in reply.split(separator: " ") { so += (so.isEmpty ? "" : " ") + word; partial(so) }
                }
                return reply
            }
        }
    }

    struct Lookup: LocalModelTool {
        let calls = Counter()
        var name: String { "lookUp" }
        var description: String { "Looks a word up." }
        var parameters: ModelSchema { .object(name: "LookUpArguments", properties: [.init(name: "word", schema: .string())]) }
        func call(arguments: JSONValue) async throws -> String {
            calls.add(arguments["word"]?.stringValue ?? "")
            return "“\(arguments["word"]?.stringValue ?? "")” means rest."
        }
    }

    final class Counter: @unchecked Sendable {
        private(set) var words: [String] = []
        func add(_ word: String) { words.append(word) }
    }

    func testLlamaSessionCallsItsToolsThenAnswersToTheSchema() async throws {
        let runner = Runner([#"{"tool":"lookUp","arguments":{"word":"sabbath"}}"#, #"{"tool":"answer"}"#,
                             #"{"found":true,"sentences":[{"text":"It means rest.","sources":[1]}]}"#])
        let tool = Lookup()
        let session = LlamaModelSession(instructions: "Answer from sources.", tools: [tool], generate: runner.generate)
        let value = try await session.respond(to: "What is sabbath?", schema: answerShape, options: ModelOptions(temperature: 0))
        XCTAssertEqual(value["sentences"]?.arrayValue?.first?["text"], "It means rest.")
        XCTAssertEqual(tool.calls.words, ["sabbath"])
        XCTAssertEqual(runner.seen.count, 3)
        // Each step is held to the step grammar: a tool's call with its arguments, or "answer".
        XCTAssertEqual(runner.seen[0].grammar, session.stepSchema.grammar)
        XCTAssertEqual(runner.seen[0].options, ModelOptions(temperature: 0, maximumTokens: 200))
        XCTAssertTrue(runner.seen[0].turns.last!.content.contains("lookUp: Looks a word up."), "the step lists the tools")
        XCTAssertTrue(runner.seen[1].turns.last!.content.contains("“sabbath” means rest."), "the next step sees what the tool returned")
        // The answer: the schema's grammar, the tool's result in its prompt, the system prompt first.
        let last = runner.seen[2]
        XCTAssertEqual(last.grammar, answerShape.grammar)
        XCTAssertEqual(last.turns.first, ChatTurn(role: "system", content: "Answer from sources."))
        XCTAssertTrue(last.turns.last!.content.contains("“sabbath” means rest."))
        XCTAssertTrue(last.turns.last!.content.contains(#""required":["found","sentences"]"#), "the schema is in the prompt")
        XCTAssertFalse(last.turns.last!.content.contains("Before you answer, you may call"), "no tool menu once it's answering")
        XCTAssertEqual(session.history.map(\.role), ["user", "assistant"])
        // The step schema takes a call to the tool or "answer", nothing else.
        XCTAssertEqual(session.stepSchema.problems(.object(["tool": "lookUp", "arguments": .object(["word": "x"])])), [])
        XCTAssertEqual(session.stepSchema.problems(.object(["tool": "answer"])), [])
        XCTAssertFalse(session.stepSchema.problems(.object(["tool": "delete", "arguments": .object([:])])).isEmpty)
    }

    func testLlamaSessionRefusesAnAnswerOfTheWrongShape() async throws {
        let session = LlamaModelSession(instructions: "", tools: [], generate: Runner([#"{"found":"yes"}"#]).generate)
        do {
            _ = try await session.respond(to: "Q", schema: answerShape, options: ModelOptions())
            XCTFail("a reply that doesn't fit the schema is refused")
        } catch LocalModelError.schemaMismatch(let problems) {
            XCTAssertTrue(problems.contains("$.found: expected true or false, got a string"), "\(problems)")
        }
        XCTAssertTrue(session.history.isEmpty, "a refused answer isn't kept as a turn")
    }

    func testLlamaSessionStopsCallingWhenAToolRepeatsAndRefusesUnknownTools() async throws {
        let call = #"{"tool":"lookUp","arguments":{"word":"x"}}"#
        let runner = Runner([call, call, "Done."])
        let tool = Lookup()
        let text = try await LlamaModelSession(instructions: "", tools: [tool], generate: runner.generate).respond(to: "Q")
        XCTAssertEqual(text, "Done.")
        XCTAssertEqual(tool.calls.words, ["x"], "the same call again ends the calls")
        XCTAssertNil(runner.seen[2].grammar, "a text answer has no grammar")

        let unknown = Runner([#"{"tool":"erase","arguments":{}}"#])
        do {
            _ = try await LlamaModelSession(instructions: "", tools: [tool], generate: unknown.generate).respond(to: "Q")
            XCTFail("an unknown tool is refused")
        } catch LocalModelError.unknownTool(let name) { XCTAssertEqual(name, "erase") }

        // Three calls at most, then it answers.
        let many = Runner([#"{"tool":"lookUp","arguments":{"word":"a"}}"#, #"{"tool":"lookUp","arguments":{"word":"b"}}"#,
                           #"{"tool":"lookUp","arguments":{"word":"c"}}"#, "Done."])
        let counted = Lookup()
        _ = try await LlamaModelSession(instructions: "", tools: [counted], generate: many.generate).respond(to: "Q")
        XCTAssertEqual(counted.calls.words, ["a", "b", "c"])
        XCTAssertEqual(many.seen.count, 4)
    }

    func testLlamaSessionStreamsTheAnswerAsItGrowsAndKeepsTheConversation() async throws {
        let runner = Runner(["Rest is trust.", "Yes."])
        let session = LlamaModelSession(instructions: "Be brief.", tools: [], generate: runner.generate)
        var snapshots: [String] = []
        for try await snapshot in session.streamResponse(to: "What is rest?", options: ModelOptions()) { snapshots.append(snapshot) }
        XCTAssertEqual(snapshots.first, "Rest")
        XCTAssertEqual(snapshots.last, "Rest is trust.")
        XCTAssertEqual(snapshots, snapshots.sorted { $0.count < $1.count }, "each snapshot is the whole answer so far")
        _ = try await session.respond(to: "Really?")
        XCTAssertEqual(runner.seen[1].turns.map(\.role), ["system", "user", "assistant", "user"], "the second turn sees the first")
        XCTAssertEqual(runner.seen[1].turns[2].content, "Rest is trust.")
    }

    #if canImport(llama)
    func testAThoughtIsNotPartOfTheReply() {
        XCTAssertEqual(LlamaChatRunner.visible("<think>\nhmm\n</think>\n\nYes."), "Yes.")
        XCTAssertEqual(LlamaChatRunner.visible("Yes.<think>unfinished"), "Yes.")
        XCTAssertEqual(LlamaChatRunner.visible(" plain "), "plain")
    }
    #endif

    // MARK: Choosing a model

    /// Automatic takes llama.cpp's chat model when it's here (it answered better on made-up notes),
    /// else Apple's; Labs' choice is kept by name.
    func testAutomaticTakesTheChatModelWhenItIsHere() {
        let llama = FakeLanguageModel(), apple = FakeLanguageModel()
        llama.name = "llama"
        apple.name = "apple"
        XCTAssertEqual(LocalModels.automatic(llama: llama, apple: apple).name, "llama")
        llama.availability = .unavailable("no chat model")
        XCTAssertEqual(LocalModels.automatic(llama: llama, apple: apple).name, "apple")
        apple.availability = .unavailable("Apple Intelligence is off")
        XCTAssertEqual(LocalModels.automatic(llama: llama, apple: apple).name, "apple", "Apple's says why")
        XCTAssertEqual(LocalModels.Choice.allCases.map(\.rawValue), ["automatic", "apple", "llama"])
        XCTAssertEqual(LocalModels.model(for: .apple).id, "apple")
        XCTAssertEqual(LocalModels.model(for: .llama).id, "llama")
    }

    func testAChatModelInTheReferenceFolderComesFirst() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-chat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("GGUF".utf8).write(to: folder.appending(path: LlamaLanguageModel.fileName))
        let found = LlamaLanguageModel.onThisDevice(folder: folder)
        XCTAssertEqual(found.file?.lastPathComponent, LlamaLanguageModel.fileName)
        XCTAssertEqual(found.availability, .available)
        let none = LlamaLanguageModel(file: nil, label: "")
        XCTAssertFalse(none.availability.isAvailable)
        XCTAssertNotNil(none.availability.reason)
        XCTAssertTrue(none.makeSession(instructions: "", tools: []) is UnavailableSession)
        // Ollama's manifest finds its GGUF, and none without the file.
        let home = folder.appending(path: "home")
        let manifests = home.appending(path: ".ollama/models/manifests/registry.ollama.ai/library/qwen3.5")
        try FileManager.default.createDirectory(at: manifests, withIntermediateDirectories: true)
        try Data(#"{"layers":[{"mediaType":"application/vnd.ollama.image.model","digest":"sha256:abc"}]}"#.utf8).write(to: manifests.appending(path: "9b"))
        XCTAssertNil(LlamaLanguageModel.ollamaBlob(name: "qwen3.5", tag: "9b", home: home))
        let blobs = home.appending(path: ".ollama/models/blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data().write(to: blobs.appending(path: "sha256-abc"))
        XCTAssertEqual(LlamaLanguageModel.ollamaBlob(name: "qwen3.5", tag: "9b", home: home)?.lastPathComponent, "sha256-abc")
    }

    func testAnUnavailableSessionSaysWhy() async {
        let session = UnavailableSession(reason: "No model here")
        do { _ = try await session.respond(to: "Q"); XCTFail() } catch { XCTAssertEqual(error.localizedDescription, "No model here") }
        do { for try await _ in session.streamResponse(to: "Q", options: ModelOptions()) {}; XCTFail() } catch {
            XCTAssertEqual(error as? LocalModelError, .unavailable("No model here"))
        }
    }

    // MARK: Mark reading's clean-up, as before, through the API

    func testMarkReadingCleanupAsksTheModelAsBefore() async {
        let model = FakeLanguageModel([.init(.text("the word"))])
        let cleaned = await MarkReadingWorker.cleanup("teh word", vocabulary: ["grace"], model: model)
        XCTAssertEqual(cleaned, "the word")
        let call = model.calls.first
        XCTAssertEqual(call?.options, ModelOptions(temperature: 0, maximumTokens: 160))
        XCTAssertTrue(call?.instructions.hasPrefix("You proofread an OCR reading of handwriting.") == true)
        XCTAssertEqual(call?.prompt, "Local spelling vocabulary: grace\nOCR reading:\nteh word")
        XCTAssertEqual(call?.toolNames, [])
        // No model here, or no answer: nothing, as before.
        let off = FakeLanguageModel()
        off.availability = .unavailable("off")
        let none = await MarkReadingWorker.cleanup("teh", vocabulary: [], model: off)
        XCTAssertNil(none)
        XCTAssertEqual(off.sessions, 0)
        let failing = await MarkReadingWorker.cleanup("teh", vocabulary: [], model: FakeLanguageModel([.init(.error(LocalModelError.exceededContext))]))
        XCTAssertNil(failing)
        XCTAssertEqual(AppleLanguageModel().id, "apple", "Apple's model is still the default")
    }

    // MARK: Apple's model

    func testAppleTakesTheSchemasAndTools() async throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else { throw XCTSkip("Foundation Models needs macOS 26") }
        XCTAssertNoThrow(try answerShape.appleSchema())
        let tool = SearchMyNotesTool(search: FakeAskSearch(hits: ["rest": [.note("n1", "Example 1:2", "Rest is trust.")]]), book: AskSourceBook())
        let bridged = AppleTool(tool)
        XCTAssertEqual(bridged.name, "searchMyNotes")
        XCTAssertEqual(bridged.description, tool.description)
        let output = try await bridged.call(arguments: try GeneratedContent(json: #"{"keywords":"rest"}"#))
        XCTAssertEqual(output, "[1] Note, Example 1:2 (1 Oct 2026):\nRest is trust.")
        let step = LlamaModelSession(instructions: "", tools: [tool], generate: { _, _, _, _ in "" }).stepSchema
        XCTAssertNoThrow(try step.appleSchema(), "an anyOf of objects converts")
        #else
        throw XCTSkip("no Foundation Models in this SDK")
        #endif
    }

    /// Apple's model on this Mac, when Apple Intelligence is on: guided generation fits the schema.
    func testAppleModelAnswersToTheSchemaOnThisMac() async throws {
        let model = AppleLanguageModel()
        guard model.availability.isAvailable else {
            FileHandle.standardError.write(Data("⚠️ SKIPPED testAppleModelAnswersToTheSchemaOnThisMac: \(model.availability.reason ?? "")\n".utf8))
            throw XCTSkip("Apple's model isn't available here: \(model.availability.reason ?? "")")
        }
        let session = model.makeSession(instructions: AskMyNotes.instructions, tools: [])
        let prompt = AskMyNotes.prompt("What did I write about the colour of the gate?",
                                       sources: "[1] Note, Example 1:2 (1 Oct 2026):\nThe garden gate is painted green.")
        let value: JSONValue
        do {
            value = try await session.respond(to: prompt, schema: answerShape, options: ModelOptions(temperature: 0, maximumTokens: 200))
        } catch where Self.isSystemRefusal(error) {
            // The model said it was available, then a system service refused (page-photos' gate,
            // 2026-10-29: FoundationModels error -1, SensitiveContentAnalysisML error 15): not an
            // answer to judge. Said in the log; a reply that misses the schema still fails below.
            FileHandle.standardError.write(Data("⚠️ SKIPPED testAppleModelAnswersToTheSchemaOnThisMac: the system refused: \(error)\n".utf8))
            throw XCTSkip("Apple's model refused here: \(error.localizedDescription)")
        }
        XCTAssertEqual(answerShape.problems(value), [])
        XCTAssertNotNil(value["found"]?.boolValue)
    }

    /// The system refusing (a raw Foundation Models error, or generation stopped by the system), as
    /// opposed to the app's own reading of the model's answer: only the first may skip the test
    /// above (lane gate-evidence).
    static func isSystemRefusal(_ error: Error) -> Bool {
        if let mine = error as? LocalModelError {
            // Generation stopped by the system for a named cause; any other stop (an unsupported
            // guide: the app's own schema) fails the test.
            if case .stopped(let why) = mine {
                return ["guardrail", "rate", "asset", "concurrent"].contains { why.lowercased().contains($0) }
            }
            return false
        }
        let ns = error as NSError
        return ns.domain.contains("FoundationModels") || "\(ns.userInfo)".contains("SensitiveContentAnalysis")
    }

    func testOnlyASystemRefusalMaySkipTheAppleModelTest() {
        XCTAssertTrue(Self.isSystemRefusal(NSError(domain: "FoundationModels.LanguageModelError", code: -1)))
        XCTAssertTrue(Self.isSystemRefusal(NSError(domain: "SomeDomain", code: 15, userInfo: ["why": "com.apple.SensitiveContentAnalysisML error 15"])))
        XCTAssertTrue(Self.isSystemRefusal(LocalModelError.stopped("The request was blocked by a guardrail")))
        XCTAssertTrue(Self.isSystemRefusal(LocalModelError.stopped("Rate limited")))
        XCTAssertFalse(Self.isSystemRefusal(LocalModelError.stopped("Unsupported guide")), "the app's own schema fault")
        // The app's own reading of an answer fails the test, never skips it.
        XCTAssertFalse(Self.isSystemRefusal(LocalModelError.schemaMismatch(["found is missing"])))
        XCTAssertFalse(Self.isSystemRefusal(LocalModelError.unreadable("bad JSON")))
        XCTAssertFalse(Self.isSystemRefusal(LocalModelError.exceededContext))
        XCTAssertFalse(Self.isSystemRefusal(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "parse"))))
        XCTAssertFalse(Self.isSystemRefusal(NSError(domain: NSCocoaErrorDomain, code: 3840)))  // JSON parse
    }

    // MARK: llama.cpp on this Mac

    /// The real llama.cpp path on a tiny prompt, when a chat model is here (Ollama's qwen3.5 9B or
    /// Gemma 4 E4B, or chat-model.gguf in the reference folder): a short reply, then a reply held to
    /// a schema's grammar that fits it.
    func testLlamaAnswersATinyPromptOnThisMac() async throws {
        let model = LlamaLanguageModel.onThisDevice()
        guard model.availability.isAvailable else {
            FileHandle.standardError.write(Data("⚠️ SKIPPED testLlamaAnswersATinyPromptOnThisMac: \(model.availability.reason ?? "no chat model")\n".utf8))
            throw XCTSkip("No llama.cpp chat model on this Mac: \(model.availability.reason ?? "")")
        }
        let started = Date()
        let session = model.makeSession(instructions: "You answer in as few words as possible.", tools: [])
        let reply = try await session.respond(to: "Reply with the single word yes.", options: ModelOptions(temperature: 0, maximumTokens: 12))
        XCTAssertFalse(reply.isEmpty, "\(model.name) said nothing")
        XCTAssertFalse(reply.contains("<think>"))
        let shape = ModelSchema.object(name: "Reply", properties: [
            .init(name: "word", schema: .choice(name: "YesNo", values: ["yes", "no"])),
            .init(name: "count", description: "How many words you were asked for", schema: .integer())])
        let value = try await session.respond(to: "Answer yes, and how many words: one.", schema: shape, options: ModelOptions(temperature: 0, maximumTokens: 40))
        XCTAssertEqual(shape.problems(value), [])
        print("llama.cpp on this Mac: \(model.name) replied “\(reply)” then \(value.jsonString) in \(Int(Date().timeIntervalSince(started))) s")
    }
}
