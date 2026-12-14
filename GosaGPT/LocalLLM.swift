import Foundation
#if canImport(llama)
import llama
#endif

/// Каталог загружаемых локальных LLM (GGUF, llama.cpp + Metal).
/// Размер и RAM показываются ДО загрузки; модель не встроена в IPA.
struct LocalModelInfo: Identifiable {
    let id: String
    let name: String
    let fileName: String
    let url: String
    let sizeMB: Int
    let ramMB: Int
    let note: String
    var context: Int = 4096
    var risk: String = ""
    var sizeText: String { sizeMB >= 1024 ? String(format: "%.1f ГБ", Double(sizeMB) / 1024) : "\(sizeMB) МБ" }
}

enum LocalCatalog {
    static let models: [LocalModelInfo] = [
        .init(id: "qwen05", name: "Qwen2.5 0.5B Instruct Q4_K_M", fileName: "qwen2.5-0.5b-instruct-q4_k_m.gguf",
              url: "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf",
              sizeMB: 491, ramMB: 700, note: "Самая лёгкая и быстрая, русский слабый. Для проверки офлайна."),
        .init(id: "qwen15", name: "Qwen2.5 1.5B Instruct Q4_K_M", fileName: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
              url: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf",
              sizeMB: 1120, ramMB: 1500, note: "Баланс для iPhone 16: русский заметно лучше 0.5B."),
        .init(id: "qwen3", name: "Qwen2.5 3B Instruct Q4_K_M", fileName: "qwen2.5-3b-instruct-q4_k_m.gguf",
              url: "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf",
              sizeMB: 2100, ramMB: 2600, note: "Сильная локальная, нагрев умеренный."),
        .init(id: "qwen3-4b", name: "Qwen3 4B Q4_K_M ★ по умолчанию", fileName: "Qwen3-4B-Q4_K_M.gguf",
              url: "https://huggingface.co/Qwen/Qwen3-4B-GGUF/resolve/main/Qwen3-4B-Q4_K_M.gguf",
              sizeMB: 2497, ramMB: 3000, note: "Модель по умолчанию: около 3 ГБ RAM, лучший баланс качества/скорости на iPhone 16 (8 ГБ).", context: 4096),
        .init(id: "qwen3-8b", name: "Qwen3 8B Q4_K_M — гигант", fileName: "Qwen3-8B-Q4_K_M.gguf",
              url: "https://huggingface.co/Qwen/Qwen3-8B-GGUF/resolve/main/Qwen3-8B-Q4_K_M.gguf",
              sizeMB: 5028, ramMB: 5600, note: "Максимально большая разумная для 8 ГБ RAM. Медленнее, сильный нагрев, закрой другие приложения.", context: 2048, risk: "⚠️ Риск вылета (jetsam) средний-высокий: iOS может убить приложение при нехватке памяти."),
        .init(id: "qwen3-14b-iq2", name: "Qwen3 14B IQ2_M — экстремум", fileName: "Qwen_Qwen3-14B-IQ2_M.gguf",
              url: "https://huggingface.co/bartowski/Qwen_Qwen3-14B-GGUF/resolve/main/Qwen_Qwen3-14B-IQ2_M.gguf",
              sizeMB: 5320, ramMB: 6100, note: "Самая большая, что физически влезает в 8 ГБ, но квант IQ2 сильно режет качество — 8B Q4 обычно умнее. Контекст короткий.", context: 1024, risk: "🚨 Экстремальный риск вылета: RAM впритык к лимиту iOS, нагрев, медленно. Эксперимент, не повседневная модель."),
    ]
    /// Папка моделей: создаётся явно, ошибка не глотается молча в вызывающем коде загрузки.
    static func ensureDir() throws -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let d = base.appendingPathComponent("Models", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var vals = URLResourceValues(); vals.isExcludedFromBackup = true
        var dd = d; try? dd.setResourceValues(vals)
        return d
    }
    static func dir() -> URL { (try? ensureDir()) ?? FileManager.default.temporaryDirectory.appendingPathComponent("Models", isDirectory: true) }
    /// Свободное место: максимум из volume-значений (в LiveContainer systemFreeSize врёт/занижает).
    static func freeBytes() -> Int64 {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
        var vals: [Int64] = []
        if let v = try? base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]) {
            if let x = v.volumeAvailableCapacityForImportantUsage { vals.append(x) }
            if let x = v.volumeAvailableCapacity { vals.append(Int64(x)) }
        }
        if let x = (try? FileManager.default.attributesOfFileSystem(forPath: base.path))?[.systemFreeSize] as? Int64 { vals.append(x) }
        return vals.max() ?? 0
    }
    static func fileURL(_ m: LocalModelInfo) -> URL { dir().appendingPathComponent(m.fileName) }
    static func isDownloaded(_ m: LocalModelInfo) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL(m).path),
              let size = attrs[.size] as? Int64 else { return false }
        return size > Int64(m.sizeMB) * 1_000_000 / 2
    }
    static func downloadedSizeMB(_ m: LocalModelInfo) -> Int {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL(m).path),
              let size = attrs[.size] as? Int64 else { return 0 }
        return Int(size / 1_000_000)
    }
}

/// Загрузка модели с реальным прогрессом, отменой и удалением.
@MainActor
final class ModelDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var downloadingID: String?
    @Published var progress: Double = 0
    @Published var status: String = ""
    private var task: URLSessionDownloadTask?
    private var target: LocalModelInfo?
    nonisolated(unsafe) private var pendingTarget: LocalModelInfo?
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    func download(_ m: LocalModelInfo) {
        guard downloadingID == nil, let url = URL(string: m.url) else { return }
        // Папку создаём ДО загрузки; место только предупреждаем, не блокируем:
        // в LiveContainer проверка свободного места занижала цифру и мешала скачиванию.
        do { _ = try LocalCatalog.ensureDir() } catch {
            status = "⚠️ Не удалось создать папку Models: \(error.localizedDescription)"; return
        }
        let free = LocalCatalog.freeBytes()
        let warn = free > 0 && free < Int64(m.sizeMB) * 1_000_000
        pendingTarget = m
        target = m; downloadingID = m.id; progress = 0
        status = warn ? "Скачиваю \(m.name)… (место по проверке впритык, пробую всё равно)" : "Скачиваю \(m.name) (\(m.sizeText))…"
        task = session.downloadTask(with: url)
        task?.resume()
    }
    func cancel() {
        task?.cancel(); task = nil; downloadingID = nil; progress = 0
        status = "Загрузка отменена."
    }
    func delete(_ m: LocalModelInfo) {
        try? FileManager.default.removeItem(at: LocalCatalog.fileURL(m))
        status = "\(m.name) удалена."
        objectWillChange.send()
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in self.progress = p }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // ВАЖНО: временный файл живёт только до возврата из этого метода.
        // Перемещаем СИНХРОННО здесь, а не в Task — раньше tmp уже удалялся системой.
        guard let m = pendingTarget else { return }
        var result: String
        do {
            let dir = try LocalCatalog.ensureDir()
            let dest = dir.appendingPathComponent(m.fileName)
            let staging = dir.appendingPathComponent(m.fileName + ".part")
            try? FileManager.default.removeItem(at: staging)
            do { try FileManager.default.moveItem(at: location, to: staging) }
            catch { try FileManager.default.copyItem(at: location, to: staging) }
            let size = (try? FileManager.default.attributesOfItem(atPath: staging.path))?[.size] as? Int64 ?? 0
            guard size > Int64(m.sizeMB) * 1_000_000 / 2 else {
                try? FileManager.default.removeItem(at: staging)
                throw NSError(domain: "GosaGPT", code: 1, userInfo: [NSLocalizedDescriptionKey: "скачалось только \(size / 1_000_000) МБ из ~\(m.sizeMB) МБ, попробуй ещё раз"])
            }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: staging, to: dest)
            result = "✅ \(m.name) загружена (\(LocalCatalog.downloadedSizeMB(m)) МБ). Выбери её активной ниже."
        } catch {
            result = "⚠️ Не удалось сохранить модель: \(error.localizedDescription)"
        }
        Task { @MainActor in
            self.status = result
            self.downloadingID = nil; self.progress = 0; self.task = nil; self.pendingTarget = nil
        }
    }
    nonisolated func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        Task { @MainActor in
            self.status = "⚠️ Ошибка загрузки: \(error.localizedDescription)"
            self.downloadingID = nil; self.progress = 0; self.task = nil
        }
    }
}

struct LocalGenResult { var text: String; var tokensPerSec: Double; var tokens: Int }

/// Настоящая локальная LLM через llama.cpp (Metal). Не эвристика.
/// Работает без Apple Intelligence и без ключа, после загрузки GGUF.
final class LlamaEngine: @unchecked Sendable {
    static let shared = LlamaEngine()
    private let queue = DispatchQueue(label: "gosagpt.llama", qos: .userInitiated)
    private var loadedPath: String = ""
    private var cancelFlag = false
    private let lock = NSLock()
    #if canImport(llama)
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    #endif

    var isLinked: Bool {
        #if canImport(llama)
        return true
        #else
        return false
        #endif
    }
    func cancel() { lock.lock(); cancelFlag = true; lock.unlock() }
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelFlag }

    func unload() {
        queue.async { [self] in
            #if canImport(llama)
            if let ctx { llama_free(ctx); self.ctx = nil }
            if let model { llama_model_free(model); self.model = nil }
            loadedPath = ""
            #endif
        }
    }

    /// Стриминг: onPartial получает полный текст по мере генерации.
    func generate(modelURL: URL, system: String, history: [(String, String)], user: String,
                  temperature: Double, maxTokens: Int, context: Int = 4096,
                  onPartial: @escaping @Sendable (String) -> Void) async throws -> LocalGenResult {
        #if canImport(llama)
        return try await withCheckedThrowingContinuation { cont in
            queue.async { [self] in
                do {
                    let r = try self.run(modelURL: modelURL, system: system, history: history,
                                         user: user, temperature: temperature,
                                         maxTokens: maxTokens, context: context, onPartial: onPartial)
                    cont.resume(returning: r)
                } catch { cont.resume(throwing: error) }
            }
        }
        #else
        throw NSError(domain: "GosaGPT", code: -2,
                      userInfo: [NSLocalizedDescriptionKey: "llama.cpp не слинкован в этой сборке"])
        #endif
    }

    #if canImport(llama)
    private func ensureLoaded(_ url: URL, context: Int = 4096) throws {
        if loadedPath == url.path + "#\(context)", model != nil, ctx != nil { return }
        if let ctx { llama_free(ctx); self.ctx = nil }
        if let model { llama_model_free(model); self.model = nil }
        llama_backend_init()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99 // все слои на Metal
        guard let m = llama_model_load_from_file(url.path, mp) else {
            throw NSError(domain: "GosaGPT", code: -3,
                          userInfo: [NSLocalizedDescriptionKey: "Не удалось загрузить GGUF (файл битый или мало памяти)"])
        }
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(context)
        cp.n_batch = 512
        cp.n_threads = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
        cp.n_threads_batch = cp.n_threads
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            throw NSError(domain: "GosaGPT", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "Не удалось создать контекст llama.cpp"])
        }
        model = m; ctx = c; loadedPath = url.path + "#\(context)"
    }

    private func run(modelURL: URL, system: String, history: [(String, String)], user: String,
                     temperature: Double, maxTokens: Int, context: Int = 4096,
                     onPartial: @escaping @Sendable (String) -> Void) throws -> LocalGenResult {
        lock.lock(); cancelFlag = false; lock.unlock()
        try ensureLoaded(modelURL, context: context)
        guard let model, let ctx else { throw NSError(domain: "GosaGPT", code: -5) }
        let vocab = llama_model_get_vocab(model)
        if let mem = llama_get_memory(ctx) { llama_memory_clear(mem, true) }

        // ChatML (Qwen): system + история + user + начало assistant
        var prompt = "<|im_start|>system\n\(system)<|im_end|>\n"
        for (role, text) in history.suffix(8) {
            prompt += "<|im_start|>\(role)\n\(String(text.prefix(3000)))<|im_end|>\n"
        }
        prompt += "<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"

        let promptBytes = Array(prompt.utf8)
        var tokens = [llama_token](repeating: 0, count: promptBytes.count + 16)
        let n = promptBytes.withUnsafeBufferPointer { buf in
            tokens.withUnsafeMutableBufferPointer { tb in
                llama_tokenize(vocab, buf.baseAddress.map { UnsafePointer<CChar>(OpaquePointer($0)) },
                               Int32(promptBytes.count), tb.baseAddress, Int32(tb.count), false, true)
            }
        }
        guard n > 0 else { throw NSError(domain: "GosaGPT", code: -6,
            userInfo: [NSLocalizedDescriptionKey: "Токенизация не удалась"]) }
        tokens = Array(tokens.prefix(Int(n)))
        // Оставляем место под ответ в контексте 4096
        if tokens.count > context - maxTokens - 16 {
            tokens = Array(tokens.suffix(max(256, context - maxTokens - 16)))
        }
        // Prompt по чанкам
        var offset = 0
        while offset < tokens.count {
            if cancelled { throw CancellationError() }
            let chunk = Array(tokens[offset..<min(offset + 512, tokens.count)])
            var mutable = chunk
            let rc = mutable.withUnsafeMutableBufferPointer { bp in
                llama_decode(ctx, llama_batch_get_one(bp.baseAddress, Int32(chunk.count)))
            }
            guard rc == 0 else { throw NSError(domain: "GosaGPT", code: Int(rc),
                userInfo: [NSLocalizedDescriptionKey: "llama_decode prompt: код \(rc)"]) }
            offset += chunk.count
        }
        // Сэмплер
        let sparams = llama_sampler_chain_default_params()
        guard let smpl = llama_sampler_chain_init(sparams) else {
            throw NSError(domain: "GosaGPT", code: -7)
        }
        defer { llama_sampler_free(smpl) }
        llama_sampler_chain_add(smpl, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(Float(temperature)))
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(42))

        var outBytes: [UInt8] = []
        var generated = 0
        let start = Date()
        var piece = [CChar](repeating: 0, count: 256)
        while generated < maxTokens {
            if cancelled { break }
            let token = llama_sampler_sample(smpl, ctx, -1)
            llama_sampler_accept(smpl, token)
            if llama_vocab_is_eog(vocab, token) { break }
            let plen = piece.withUnsafeMutableBufferPointer { bp in
                llama_token_to_piece(vocab, token, bp.baseAddress, Int32(bp.count), 0, false)
            }
            if plen > 0 {
                for i in 0..<Int(plen) { outBytes.append(UInt8(bitPattern: piece[i])) }
                generated += 1
                if generated % 2 == 0 {
                    onPartial(String(decoding: outBytes, as: UTF8.self))
                }
            }
            var one: [llama_token] = [token]
            let rc = one.withUnsafeMutableBufferPointer { bp in
                llama_decode(ctx, llama_batch_get_one(bp.baseAddress, 1))
            }
            guard rc == 0 else { break }
        }
        let elapsed = max(Date().timeIntervalSince(start), 0.001)
        let text = String(decoding: outBytes, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        onPartial(text)
        return LocalGenResult(text: text, tokensPerSec: Double(generated) / elapsed, tokens: generated)
    }
    #endif
}
