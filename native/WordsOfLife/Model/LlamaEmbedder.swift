import Foundation
#if canImport(llama)
import llama
#endif

/// The model behind search by meaning, Ollama's `qwen3-embedding:0.6b`, as one GGUF file the app can
/// run itself with llama.cpp (Packages/Llama). On the same file, llama.cpp's vectors are Ollama's
/// (cosine 1.00000 on six queries, 2026-10-06), so the vectors Python made on the Mac for
/// meaning.sqlite3 are searched the same way everywhere:
/// - on the Mac, Ollama answers as before, and the app runs the model itself when Ollama isn't
///   running (it reads the GGUF from Ollama's own folder);
/// - iPhone and iPad have no Ollama: the Mac sends the file with the library through iCloud Drive
///   (ReferenceSync, as `qwen3-embedding-0.6b.gguf`), and the app runs it.
/// Nothing leaves the device either way.
enum EmbeddingModel {
    static let fileName = "qwen3-embedding-0.6b.gguf"

    /// Where the app finds the model: the reference folder (iPhone and iPad, from iCloud), else on
    /// the Mac, Ollama's copy.
    static var url: URL? {
        let synced = ReferenceData.folder.appending(path: fileName)
        if FileManager.default.fileExists(atPath: synced.path) { return synced }
        #if os(macOS)
        return ollamaBlob()
        #else
        return nil
        #endif
    }

    static var isAvailable: Bool { canRun && url != nil }

    /// Whether this build can run a model at all (llama.cpp linked).
    static var canRun: Bool {
        #if canImport(llama)
        true
        #else
        false
        #endif
    }

    #if os(macOS)
    /// Ollama's file for the model, from its manifest (`ollama pull qwen3-embedding:0.6b` puts it there).
    static func ollamaBlob(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let models = home.appending(path: ".ollama/models")
        let manifest = models.appending(path: "manifests/registry.ollama.ai/library/qwen3-embedding/0.6b")
        guard let data = try? Data(contentsOf: manifest),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let layers = object["layers"] as? [[String: Any]],
              let digest = layers.first(where: { $0["mediaType"] as? String == "application/vnd.ollama.image.model" })?["digest"] as? String
        else { return nil }
        let blob = models.appending(path: "blobs/" + digest.replacingOccurrences(of: ":", with: "-"))
        return FileManager.default.fileExists(atPath: blob.path) ? blob : nil
    }
    #endif

    /// Unit vectors, full length, from the model in the app.
    static func embed(_ texts: [String]) async throws -> [[Float]] {
        #if canImport(llama)
        guard let url else {
            #if os(macOS)
            throw VaultData.MeaningError.unavailable("Ollama isn’t running on this Mac (open the Ollama app)")
            #else
            throw VaultData.MeaningError.unavailable("Search by meaning needs its model from the Mac: it comes with the library through iCloud (Open library › Library on this device)")
            #endif
        }
        return try await LlamaEmbedder.shared.embed(texts, model: url)
        #else
        throw VaultData.MeaningError.unavailable("Search by meaning isn’t in this build")
        #endif
    }
}

#if canImport(llama)
/// llama.cpp running the embedding model: one model and context, loaded on first use and kept,
/// used by one search at a time (an actor, off the main thread).
actor LlamaEmbedder {
    static let shared = LlamaEmbedder()
    /// Tokens a text may have: queries are short, and notes' texts are cut at 2,000 characters.
    /// On iPhone and iPad, 512 keeps llama.cpp's Metal compute buffer ~16× smaller (preventing
    /// jetsam spikes) while still covering queries and note digests without loss.
    #if os(iOS)
    static let contextTokens: Int32 = 512
    #else
    static let contextTokens: Int32 = 2048
    #endif

    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loaded: URL?
    private var idleTask: Task<Void, Never>?
    static let idleUnloadSeconds: Double = 120
    private static let backend: Void = llama_backend_init()

    /// Frees the loaded model and Metal buffers when idle or under memory pressure (reloads on next search).
    func unload() {
        idleTask?.cancel()
        idleTask = nil
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil
        model = nil
        loaded = nil
        if self === Self.shared { AtExit.keep(model: nil, context: nil) }
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.idleUnloadSeconds))
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    enum Failure: LocalizedError {
        case load(String), tokens, decode(Int32)
        var errorDescription: String? {
            switch self {
            case .load(let name): "The meaning model (\(name)) wouldn’t load"
            case .tokens: "The text couldn’t be read into the meaning model"
            case .decode(let code): "The meaning model stopped (\(code))"
            }
        }
    }

    deinit {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }

    /// The loaded model and context, freed as the process exits. The shared embedder lives to the
    /// end, and ggml frees its Metal device in a static destructor at exit, asserting that no
    /// model's buffers are still resident (`GGML_ASSERT([rsets->data count] == 0)`,
    /// ggml-metal-device.m): every logic-test run, and the app's quit after a search by meaning,
    /// aborted there with a crash report (2026-10-06). An `atexit` handler registered after the
    /// first load runs before that destructor (exit handlers run in reverse order) and frees
    /// them first.
    private enum AtExit {
        nonisolated(unsafe) static var model: OpaquePointer?
        nonisolated(unsafe) static var context: OpaquePointer?
        nonisolated(unsafe) static var registered = false

        static func keep(model: OpaquePointer?, context: OpaquePointer?) {
            Self.model = model
            Self.context = context
            guard model != nil, !registered else { return }
            registered = true
            atexit {
                if let c = AtExit.context { llama_free(c) }
                if let m = AtExit.model { llama_model_free(m) }
                AtExit.context = nil
                AtExit.model = nil
            }
        }
    }

    func embed(_ texts: [String], model url: URL) throws -> [[Float]] {
        idleTask?.cancel()
        try load(url)
        defer { scheduleIdleUnload() }
        return try texts.map(embedOne)
    }

    private func load(_ url: URL) throws {
        if loaded == url, context != nil { return }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        context = nil
        model = nil
        loaded = nil
        if self === Self.shared { AtExit.keep(model: nil, context: nil) }
        _ = Self.backend
        var mp = llama_model_default_params()
        #if targetEnvironment(simulator)
        mp.n_gpu_layers = 0  // the simulator's Metal can't run it; its CPU can
        #else
        mp.n_gpu_layers = 99
        #endif
        guard let m = llama_model_load_from_file(url.path, mp) else { throw Failure.load(url.lastPathComponent) }
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(Self.contextTokens)
        cp.n_batch = UInt32(Self.contextTokens)
        cp.n_ubatch = UInt32(Self.contextTokens)  // a text's tokens go through in one piece
        cp.n_seq_max = 1
        cp.embeddings = true
        cp.pooling_type = LLAMA_POOLING_TYPE_LAST  // as Ollama runs qwen3-embedding
        let threads = Int32(max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 1)))
        cp.n_threads = threads
        cp.n_threads_batch = threads
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            throw Failure.load(url.lastPathComponent)
        }
        model = m
        context = c
        loaded = url
        // Only the shared embedder lives to the exit; another frees its own in deinit.
        if self === Self.shared { AtExit.keep(model: m, context: c) }
    }

    private func embedOne(_ text: String) throws -> [Float] {
        guard let model, let context else { throw Failure.load(loaded?.lastPathComponent ?? EmbeddingModel.fileName) }
        let vocab = llama_model_get_vocab(model)
        var tokens = try Self.tokens(text, vocab: vocab)
        if tokens.count > Int(Self.contextTokens) {
            // As Ollama's truncate: the start, still ending on the end-of-text token the model pools.
            let last = tokens.last!
            tokens = Array(tokens.prefix(Int(Self.contextTokens)))
            if llama_vocab_get_add_eos(vocab) { tokens[tokens.count - 1] = last }
        }
        let n = Int32(tokens.count)
        var batch = llama_batch_init(n, 0, 1)
        defer { llama_batch_free(batch) }
        for (i, token) in tokens.enumerated() {
            batch.token[i] = token
            batch.pos[i] = Int32(i)
            batch.n_seq_id[i] = 1
            batch.seq_id[i]![0] = 0
            batch.logits[i] = 1
        }
        batch.n_tokens = n
        llama_memory_clear(llama_get_memory(context), true)
        let code = llama_decode(context, batch)
        guard code == 0, let pooled = llama_get_embeddings_seq(context, 0) else { throw Failure.decode(code) }
        let dims = Int(llama_model_n_embd(model))
        return VaultData.unit(Array(UnsafeBufferPointer(start: pooled, count: dims)), dimensions: dims)
    }

    /// The text's tokens with the model's own special tokens added (as Ollama and llama-server do).
    private static func tokens(_ text: String, vocab: OpaquePointer?) throws -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        var n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        if n < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-n))
            n = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        }
        guard n > 0 else { throw Failure.tokens }
        return Array(tokens.prefix(Int(n)))
    }
}
#endif
