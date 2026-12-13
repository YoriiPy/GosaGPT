import Foundation
import Security
import Vision
import PDFKit
import AVFoundation
import Speech
import UIKit
import Network
#if canImport(FoundationModels)
import FoundationModels
#endif

enum OnDeviceAI {
    static var statusText: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Apple Foundation Models: доступна на устройстве"
            case .unavailable(let reason): return "Apple Foundation Models: недоступна (\(reason)). Включи в Настройки → Apple Intelligence и Siri, либо используй локальную GGUF-модель ниже."
            }
        }
        return "Apple Foundation Models: нужна iOS 26+"
        #else
        return "Apple Foundation Models: нет в этом SDK"
        #endif
    }
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }
    static func reply(prompt: String, instructions: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: prompt).content
        }
        #endif
        throw NSError(domain: "GosaGPT", code: -1, userInfo: [NSLocalizedDescriptionKey: statusText])
    }
}

enum Keychain {
    static func save(_ value: String, key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        if value.isEmpty { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load(key: String) -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// Реальный веб-поиск без ключа: DuckDuckGo HTML, источники сохраняются в паспорт.
enum WebSearch {
    static func search(_ query: String, limit: Int = 6) async -> [SourceRef] {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://html.duckduckgo.com/html/?q=\(q)") else { return [] }
        var req = URLRequest(url: url); req.timeoutInterval = 20
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let html = String(data: data, encoding: .utf8) else { return [] }
        var out: [SourceRef] = []
        // result__a ссылки
        let pattern = #"class="result__a" href="([^"]+)"[^>]*>(.*?)</a>"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if out.count >= limit { break }
            var href = ns.substring(with: m.range(at: 1))
            let title = stripTags(ns.substring(with: m.range(at: 2)))
            if let r = href.range(of: "uddg=") {
                let enc = String(href[r.upperBound...]).split(separator: "&").first.map(String.init) ?? ""
                href = enc.removingPercentEncoding ?? href
            }
            if href.hasPrefix("//") { href = "https:" + href }
            if href.hasPrefix("http") && !title.isEmpty {
                out.append(SourceRef(title: title, url: href))
            }
        }
        // Сниппеты по порядку
        let sp = #"class="result__snippet"[^>]*>(.*?)</a>"#
        if let sre = try? NSRegularExpression(pattern: sp) {
            let snippets = sre.matches(in: html, range: NSRange(location: 0, length: ns.length))
                .map { stripTags(ns.substring(with: $0.range(at: 1))) }
            for i in out.indices where i < snippets.count { out[i].snippet = snippets[i] }
        }
        return out
    }
    static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var currentID: UUID?
    @Published var presence: Presence = .ready
    @Published var presenceDetail: String = ""
    @Published var steps: [Step] = []
    @Published var memory: [MemoryFact] = []
    @Published var draft: String = "" { didSet { persistDraft() } }
    @Published var attachmentText: String = ""
    @Published var attachmentName: String = ""
    @Published var busy = false
    @Published var lastTask: AssistantTaskInfo?
    @Published var online = true
    @Published var queuedCount = 0

    @Published var baseURL: String { didSet { UserDefaults.standard.set(baseURL, forKey: "baseURL") } }
    @Published var model: String { didSet { UserDefaults.standard.set(model, forKey: "model") } }
    @Published var apiKey: String { didSet { Keychain.save(apiKey, key: "apiKey") } }
    @Published var themeRaw: String { didSet { UserDefaults.standard.set(themeRaw, forKey: "theme") } }
    @Published var memoryEnabled: Bool { didSet { UserDefaults.standard.set(memoryEnabled, forKey: "memoryEnabled") } }
    @Published var speakAnswers: Bool { didSet { UserDefaults.standard.set(speakAnswers, forKey: "speak") } }
    /// auto / cloud / apple / local / helper
    @Published var engineRaw: String { didSet { UserDefaults.standard.set(engineRaw, forKey: "engine") } }
    @Published var localModelID: String { didSet { UserDefaults.standard.set(localModelID, forKey: "localModelID") } }
    @Published var temperature: Double { didSet { UserDefaults.standard.set(temperature, forKey: "temperature") } }
    @Published var maxTokens: Int { didSet { UserDefaults.standard.set(maxTokens, forKey: "maxTokens") } }
    @Published var emojiEnabled: Bool { didSet { UserDefaults.standard.set(emojiEnabled, forKey: "emoji") } }
    @Published var detailRaw: String { didSet { UserDefaults.standard.set(detailRaw, forKey: "detail") } }
    @Published var presenceDetailLevel: String { didSet { UserDefaults.standard.set(presenceDetailLevel, forKey: "presenceLevel") } }
    /// balance / speed / quality / privacy — авто-роутер моделей
    @Published var routerRaw: String { didSet { UserDefaults.standard.set(routerRaw, forKey: "router") } }
    @Published var routerReason: String = ""

    private var workTask: Task<Void, Never>?
    private var queue: [(String, String, String, Mode, UUID)] = []
    private let synth = AVSpeechSynthesizer()
    private let monitor = NWPathMonitor()

    init() {
        let d = UserDefaults.standard
        baseURL = d.string(forKey: "baseURL") ?? "https://api.openai.com/v1"
        model = d.string(forKey: "model") ?? "gpt-4o-mini"
        apiKey = Keychain.load(key: "apiKey")
        themeRaw = d.string(forKey: "theme") ?? "system"
        memoryEnabled = d.object(forKey: "memoryEnabled") as? Bool ?? true
        speakAnswers = d.bool(forKey: "speak")
        engineRaw = d.string(forKey: "engine") ?? "auto"
        localModelID = d.string(forKey: "localModelID") ?? "qwen3-4b"
        temperature = d.object(forKey: "temperature") as? Double ?? 0.7
        maxTokens = d.object(forKey: "maxTokens") as? Int ?? 768
        emojiEnabled = d.object(forKey: "emoji") as? Bool ?? true
        detailRaw = d.string(forKey: "detail") ?? "normal"
        presenceDetailLevel = d.string(forKey: "presenceLevel") ?? "standard"
        routerRaw = d.string(forKey: "router") ?? "balance"
        load()
        if conversations.isEmpty { conversations = [Conversation()] }
        currentID = conversations.first?.id
        draft = conversations.first?.draft ?? ""
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.online = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "gosagpt.net"))
    }

    var current: Conversation? { conversations.first { $0.id == currentID } }
    var currentIndex: Int? { conversations.firstIndex { $0.id == currentID } }
    var localModel: LocalModelInfo { LocalCatalog.models.first { $0.id == localModelID } ?? LocalCatalog.models[1] }
    var localReady: Bool { LocalCatalog.models.contains { LocalCatalog.isDownloaded($0) } && LlamaEngine.shared.isLinked }

    private func fileURL(_ name: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
    }
    func save() {
        if let data = try? JSONEncoder().encode(conversations) { try? data.write(to: fileURL("chats.json"), options: .atomic) }
        if let data = try? JSONEncoder().encode(memory) { try? data.write(to: fileURL("memory.json"), options: .atomic) }
    }
    private func load() {
        if let data = try? Data(contentsOf: fileURL("chats.json")),
           let v = try? JSONDecoder().decode([Conversation].self, from: data) { conversations = v }
        if let data = try? Data(contentsOf: fileURL("memory.json")),
           let v = try? JSONDecoder().decode([MemoryFact].self, from: data) { memory = v }
    }
    private func persistDraft() {
        guard let i = currentIndex, conversations[i].draft != draft else { return }
        conversations[i].draft = draft
    }
    func selectChat(_ id: UUID) {
        persistDraft(); save()
        currentID = id
        draft = current?.draft ?? ""
    }
    func newChat() {
        persistDraft()
        let c = Conversation()
        conversations.insert(c, at: 0)
        currentID = c.id; draft = ""
        save()
    }
    func deleteChat(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        if conversations.isEmpty { conversations = [Conversation()] }
        if currentID == id { currentID = conversations.first?.id; draft = current?.draft ?? "" }
        save()
    }
    func togglePinChat(_ id: UUID) {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].pinned.toggle(); save()
    }
    func branch(from messageID: UUID) {
        guard let c = current, let idx = c.messages.firstIndex(where: { $0.id == messageID }) else { return }
        var copy = Conversation()
        copy.title = c.title + " (ветка)"
        copy.messages = Array(c.messages[...idx])
        copy.modeRaw = c.modeRaw
        conversations.insert(copy, at: 0)
        currentID = copy.id; draft = ""
        save()
    }
    func setMode(_ m: Mode) {
        guard let i = currentIndex else { return }
        conversations[i].modeRaw = m.rawValue; save()
    }
    func togglePinMessage(_ id: UUID) {
        guard let i = currentIndex, let j = conversations[i].messages.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].messages[j].pinned.toggle(); save()
    }

    func cancel() {
        presence = .cancelling
        workTask?.cancel()
        LlamaEngine.shared.cancel()
        queue.removeAll(); queuedCount = 0
        busy = false
        presence = .cancelled
        presenceDetail = "Работа остановлена, уже полученный частичный результат сохранён в чате."
    }

    private func setStep(_ idx: Int, _ status: String, _ summary: String = "", tool: String = "") {
        guard steps.indices.contains(idx) else { return }
        steps[idx].status = status
        if status == "выполняется" { steps[idx].startedAt = Date() }
        if status == "завершён" || status == "ошибка" || status == "пропущен" { steps[idx].finishedAt = Date() }
        if !summary.isEmpty { steps[idx].summary = summary }
        if !tool.isEmpty { steps[idx].toolName = tool }
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachmentText.isEmpty, let i = currentIndex else { return }
        let mode = conversations[i].mode
        let attach = attachmentText, attachName = attachmentName
        draft = ""; attachmentText = ""; attachmentName = ""
        let userText = attach.isEmpty ? text : (text.isEmpty ? "Проанализируй вложение" : text)
        if busy {
            queue.append((userText, attach, attachName, mode, conversations[i].id))
            queuedCount = queue.count
            presenceDetail = "В очереди: \(queue.count). Текущая задача завершится — начну следующую."
            return
        }
        start(userText: userText, attach: attach, attachName: attachName, mode: mode, convID: conversations[i].id)
    }

    func regenerate() {
        guard !busy, let c = current,
              let lastUser = c.messages.last(where: { $0.role == "user" }) else { return }
        start(userText: lastUser.text, attach: "", attachName: "", mode: c.mode, convID: c.id, skipUserAppend: true)
    }
    func editAndResend(_ messageID: UUID, newText: String) {
        guard !busy, let i = currentIndex,
              let j = conversations[i].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[i].messages = Array(conversations[i].messages[..<j])
        save()
        start(userText: newText, attach: "", attachName: "", mode: conversations[i].mode, convID: conversations[i].id)
    }

    private func start(userText: String, attach: String, attachName: String, mode: Mode, convID: UUID, skipUserAppend: Bool = false) {
        guard let i = conversations.firstIndex(where: { $0.id == convID }) else { return }
        if !skipUserAppend {
            conversations[i].messages.append(ChatMessage(role: "user", text: userText,
                attachmentName: attachName.isEmpty ? nil : attachName, mode: mode.rawValue))
        }
        if conversations[i].title == "Новый чат" { conversations[i].title = String(userText.prefix(40)) }
        conversations[i].updatedAt = Date()
        // Плейсхолдер ответа для стриминга
        let placeholder = ChatMessage(role: "assistant", text: "", mode: mode.rawValue, location: "local")
        conversations[i].messages.append(placeholder)
        save()
        busy = true
        steps = [Step(title: "Понять запрос"), Step(title: "Память и контекст"),
                 Step(title: mode.needsWeb ? "Веб-поиск и источники" : "Инструменты"),
                 Step(title: "Модель"), Step(title: "Проверка и ответ")]
        workTask = Task { await run(text: userText, attach: attach, mode: mode, convID: convID, placeholderID: placeholder.id) }
    }

    private func updatePlaceholder(convID: UUID, id: UUID, text: String) {
        guard let i = conversations.firstIndex(where: { $0.id == convID }),
              let j = conversations[i].messages.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].messages[j].text = text
    }

    private func run(text: String, attach: String, mode: Mode, convID: UUID, placeholderID: UUID) async {
        let started = Date()
        // Иерархия: мини-анализатор → роутер → основная модель → verifier
        let downloaded = LocalCatalog.models.filter { LocalCatalog.isDownloaded($0) }
        let analysis = RequestAnalyzer.analyze(text: text, mode: mode, hasAttach: !attach.isEmpty,
            downloaded: downloaded, cloudReady: !apiKey.isEmpty && online,
            appleReady: OnDeviceAI.isAvailable, router: routerRaw)
        routerReason = analysis.summary
        // 🧠 LinovaBrain (из LinovaVM): подсказка по опыту Q-обучения
        let brainHint = LinovaBrain.hint(complexity: analysis.complexity, hasAttach: !attach.isEmpty, online: online)
        if let brainHint { routerReason += " · " + brainHint.note }
        #if canImport(ActivityKit)
        LiveActivityManager.start(status: "GosaGPT думает", detail: analysis.summary)
        #endif
        presence = .understanding; presenceDetail = analysis.summary
        setStep(0, "выполняется")
        let low = text.lowercased()
        if memoryEnabled, low.hasPrefix("запомни") {
            let fact = String(text.dropFirst("запомни".count)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            if !fact.isEmpty { memory.append(MemoryFact(text: fact)); save() }
        }
        setStep(0, "завершён", "намерение определено")
        presence = .searchingMemory; setStep(1, "выполняется")
        let relevant = memoryEnabled ? Array(memory.filter { fact in
            fact.text.lowercased().split(separator: " ").contains { $0.count > 3 && low.contains($0) }
        }.prefix(5)) : []
        setStep(1, "завершён", relevant.isEmpty ? "релевантной памяти нет" : "фактов: \(relevant.count)")

        // Веб-поиск реальный, только в веб-режимах и онлайн
        var sources: [SourceRef] = []
        var tools: [String] = []
        if mode.needsWeb && mode != .offline {
            if online {
                presence = .searchingWeb; setStep(2, "выполняется", tool: "DuckDuckGo")
                sources = await WebSearch.search(text, limit: mode == .deepResearch ? 10 : 6)
                tools.append("web-search")
                setStep(2, sources.isEmpty ? "ошибка" : "завершён",
                        sources.isEmpty ? "поиск не дал источников" : "источников: \(sources.count)")
            } else {
                setStep(2, "ошибка", "нет сети")
            }
        } else {
            setStep(2, "пропущен", attach.isEmpty ? "инструменты не нужны" : "вложение прочитано локально")
            if !attach.isEmpty { tools.append("attachment") }
        }
        if Task.isCancelled { finishCancelled(convID: convID, placeholderID: placeholderID); return }

        // Выбор движка: честно, с причиной
        presence = .choosingModel; setStep(3, "выполняется")
        let engine = pickEngine(mode: mode, text: text, hasAttach: !attach.isEmpty)
        let chosenLocal = routedLocalModel(mode: mode, text: text)
        let system = BehaviorGuide.systemPrompt(mode: mode, emoji: emojiEnabled, detail: detailRaw)
        // Маленькая локальная модель: короткий жёсткий гайд с примерами вместо длинного
        let systemLocal = BehaviorGuide.smallModelPrompt(mode: mode, emoji: emojiEnabled, detail: detailRaw)
        var userPrompt = text
        if !attach.isEmpty { userPrompt = "Вложение (OCR/текст документа):\n\(String(attach.prefix(10000)))\n\nЗапрос: \(text)" }
        if !sources.isEmpty {
            userPrompt += "\n\nИсточники реального поиска (опирайся только на них для актуальных фактов, ссылайся по номерам):\n"
                + sources.enumerated().map { "[\($0.offset + 1)] \($0.element.title) — \($0.element.url)\n\($0.element.snippet)" }.joined(separator: "\n")
        }
        if analysis.complexity >= 7 {
            userPrompt += "\n\nСложная задача — работай в несколько проходов внутри ответа: 1) план и декомпозиция на подзадачи; 2) решение каждой; 3) самокритика: слабые места, альтернативная гипотеза, что может быть неверно; 4) синтез: итоговый вывод с учётом критики. Источники и инструменты используй только реальные из контекста выше."
            tools.append("multi-pass: план→декомпозиция→самокритика→синтез")
        }
        if !relevant.isEmpty {
            userPrompt += "\n\nИзвестные факты о пользователе (память): " + relevant.map(\.text).joined(separator: "; ")
        }
        let history: [(String, String)] = (conversations.first { $0.id == convID }?.messages ?? [])
            .filter { $0.id != placeholderID && ($0.role == "user" || $0.role == "assistant") && !$0.text.isEmpty }
            .suffix(12).map { ($0.role, $0.text) }

        var answer = ""
        var location = "local"
        var modelName = "local-assistant"
        var errorText = ""
        var tokPerSec = 0.0

        switch engine {
        case "cloud":
            presence = .callingModel
            presenceDetail = "\(model) · облако · текст уйдёт провайдеру"
            modelName = model; location = "cloud"
            do {
                answer = try await callAPIStreaming(system: system, history: history, user: userPrompt, mode: mode, temp: analysis.temperature) { partial in
                    Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) }
                }
            } catch {
                if Task.isCancelled { finishCancelled(convID: convID, placeholderID: placeholderID); return }
                errorText = error.localizedDescription
                answer = fallback(text: text, attach: attach, mode: mode, why: "Облачная модель недоступна: \(errorText)")
                location = "local"; modelName = "local-assistant"
            }
        case "apple":
            presence = .localProcessing; presenceDetail = "Apple Foundation Models на устройстве"
            modelName = "Apple Foundation Models"; location = "on-device"
            do {
                answer = try await OnDeviceAI.reply(prompt: userPrompt, instructions: system)
            } catch {
                if Task.isCancelled { finishCancelled(convID: convID, placeholderID: placeholderID); return }
                errorText = error.localizedDescription
                answer = fallback(text: text, attach: attach, mode: mode, why: errorText)
                location = "local"; modelName = "local-assistant"
            }
        case "local":
            presence = .loadingModel
            presenceDetail = "\(chosenLocal.name) · llama.cpp Metal · офлайн · \(routerReason)"
            modelName = chosenLocal.name; location = "local-llm"
            do {
                let r = try await LlamaEngine.shared.generate(
                    modelURL: LocalCatalog.fileURL(chosenLocal), system: systemLocal,
                    history: history, user: userPrompt,
                    temperature: analysis.temperature, maxTokens: min(maxTokens, analysis.tokenBudget), context: chosenLocal.context
                ) { partial in
                    Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) }
                }
                answer = r.text; tokPerSec = r.tokensPerSec
                if answer.isEmpty { answer = "⚠️ Локальная модель вернула пустой ответ. Попробуй короче запрос или другую модель." }
            } catch is CancellationError {
                finishCancelled(convID: convID, placeholderID: placeholderID); return
            } catch {
                errorText = error.localizedDescription
                answer = fallback(text: text, attach: attach, mode: mode, why: "Локальная LLM: \(errorText)")
                location = "local"; modelName = "local-assistant"
            }
        default:
            presence = mode == .offline ? .offline : .localProcessing
            presenceDetail = "Локальный помощник (не LLM)"
            answer = LocalAssistant.reply(text: text, attach: attach, mode: mode, sources: sources)
        }
        if Task.isCancelled { finishCancelled(convID: convID, placeholderID: placeholderID); return }
        // Каскад: слабая малая модель → большая/облако, только если анализатор сказал надо
        if location == "local-llm", RequestAnalyzer.isWeak(answer, complexity: analysis.complexity),
           analysis.complexity >= 4 {
            if !apiKey.isEmpty && online && routerRaw != "privacy" && mode != .offline {
                presence = .callingModel; presenceDetail = "Каскад: ответ малой модели слабый → облако"
                if let better = try? await callAPIStreaming(system: system, history: history, user: userPrompt, mode: mode, temp: analysis.temperature, onPartial: { partial in
                    Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) }
                }), !better.isEmpty {
                    answer = better; location = "cloud"; modelName = model + " (каскад)"
                    tools.append("cascade→cloud")
                }
            } else if let big = downloaded.max(by: { $0.ramMB < $1.ramMB }), big.id != chosenLocal.id {
                presence = .loadingModel; presenceDetail = "Каскад: слабая модель → \(big.name)"
                if let r = try? await LlamaEngine.shared.generate(modelURL: LocalCatalog.fileURL(big),
                    system: systemLocal, history: history, user: userPrompt,
                    temperature: analysis.temperature, maxTokens: min(maxTokens, analysis.tokenBudget),
                    context: big.context, onPartial: { partial in
                        Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) }
                    }), !r.text.isEmpty {
                    answer = r.text; modelName = big.name + " (каскад)"; tokPerSec = r.tokensPerSec
                    tools.append("cascade→big-local")
                }
            }
        }
        // Второй проход для сложных: самокритика + синтез той же/облачной моделью
        if analysis.complexity >= 7, !answer.isEmpty, location == "cloud" || location == "local-llm" {
            presence = .verifying; presenceDetail = "Второй проход: самокритика и синтез"
            let critiquePrompt = "Исходный запрос: \(text)\n\nЧерновик ответа:\n\(String(answer.prefix(6000)))\n\nСделай самокритику черновика (ошибки, пробелы, выдуманное) и дай финальный синтезированный ответ лучше черновика. Не придумывай источники."
            if location == "cloud" || (!apiKey.isEmpty && online && routerRaw != "privacy") {
                if let better = try? await callAPIStreaming(system: system, history: [], user: critiquePrompt, mode: mode, temp: 0.2, onPartial: { partial in
                    Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) }
                }), better.count > 100 {
                    answer = better; tools.append("pass2: самокритика+синтез (облако)")
                }
            } else if let big = downloaded.max(by: { $0.ramMB < $1.ramMB }) {
                if let r = try? await LlamaEngine.shared.generate(modelURL: LocalCatalog.fileURL(big),
                    system: systemLocal, history: [], user: critiquePrompt, temperature: 0.2,
                    maxTokens: min(maxTokens, analysis.tokenBudget), context: big.context,
                    onPartial: { partial in Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) } }),
                   r.text.count > 100 {
                    answer = r.text; tools.append("pass2: самокритика+синтез (локально)")
                }
            }
        }
        setStep(3, errorText.isEmpty ? "завершён" : "ошибка", modelName)

        // Verifier отклоняет ответ, нарушивший гайд: модель перегенерирует под правила
        let violations = Verifier.styleViolations(answer: answer, emoji: emojiEnabled, mode: mode, userText: text)
        if !violations.isEmpty, location == "local-llm" {
            presence = .verifying
            presenceDetail = "Verifier отклонил ответ: " + violations.joined(separator: "; ") + " — перегенерация"
            let fixPrompt = userPrompt + "\n\nТвой предыдущий ответ отклонён verifier-ом за нарушение правил гайда: "
                + violations.joined(separator: "; ")
                + ". Перепиши ответ полностью по правилам: первая строка — эмодзи по смыслу + главное, эмодзи умеренно по разделам, без «Конечно!», главное в начале, факты не выдумывай."
            if let r = try? await LlamaEngine.shared.generate(modelURL: LocalCatalog.fileURL(chosenLocal),
                system: systemLocal, history: history, user: fixPrompt, temperature: 0.3,
                maxTokens: min(maxTokens, analysis.tokenBudget), context: chosenLocal.context,
                onPartial: { partial in Task { @MainActor in self.updatePlaceholder(convID: convID, id: placeholderID, text: partial) } }),
               !r.text.isEmpty {
                answer = r.text; tokPerSec = r.tokensPerSec
                tools.append("verifier: отклонён (" + violations.joined(separator: "; ") + ") → перегенерация")
            }
        }
        // Verifier
        presence = .verifying; setStep(4, "выполняется")
        var verified = "ответ не пустой"
        var unknown = ""
        if answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            answer = "⚠️ Модель вернула пустой ответ. Попробуй ещё раз или смени движок в Настройках."
            verified = "пустой ответ заменён честной ошибкой"
            presence = .partial
        }
        if mode.needsWeb && sources.isEmpty {
            unknown = "веб-поиск не дал источников — актуальность не подтверждена"
        }
        // Пост-обработка стиля: если модель пропустила эмодзи/формат гайда — доводит verifier
        let styled = Verifier.enforceStyle(answer: answer, emoji: emojiEnabled, mode: mode, userText: text)
        answer = styled.0
        if !styled.1.isEmpty { verified += "; стиль: " + styled.1.joined(separator: "; ") }
        let vWarnings = Verifier.check(answer: answer, sources: sources, userText: text, attach: attach)
        if !vWarnings.isEmpty {
            verified += "; verifier: " + vWarnings.joined(separator: "; ")
            answer += "\n\n⚠️ Проверка: " + vWarnings.joined(separator: "; ") + ". Не принимай это на веру."
        }
        if analysis.factual && sources.isEmpty && location != "cloud" {
            unknown = (unknown.isEmpty ? "" : unknown + "; ") + "фактический вопрос без источников — честно: может устареть"
        }
        if !errorText.isEmpty { unknown = (unknown.isEmpty ? "" : unknown + "; ") + errorText }
        setStep(4, "завершён", verified)

        // 🧠 LinovaBrain: запись исхода — Q-обновление, EMA, диагностика ошибки
        LinovaBrain.record(complexity: analysis.complexity, hasAttach: !attach.isEmpty, online: online,
            engine: location, success: errorText.isEmpty && !answer.isEmpty,
            weak: RequestAnalyzer.isWeak(answer, complexity: analysis.complexity),
            tokPerSec: tokPerSec, error: errorText)
        if let diag = LinovaBrain.diagnose(errorText) {
            tools.append("linova-brain: \(diag.cls) ранг \(diag.rank) — \(diag.line)")
        }
        tools.append(LinovaBrain.summary)
        let passport = AnswerPassport(model: modelName, location: location, mode: mode.rawValue,
            elapsedSec: Date().timeIntervalSince(started), tokensPerSec: tokPerSec,
            sources: sources, tools: tools + [analysis.summary], verified: verified, unknown: unknown, analysis: analysis.summary + " | план: " + analysis.plan.joined(separator: " → "))
        if let i = conversations.firstIndex(where: { $0.id == convID }),
           let j = conversations[i].messages.firstIndex(where: { $0.id == placeholderID }) {
            conversations[i].messages[j].text = answer
            conversations[i].messages[j].location = location
            conversations[i].messages[j].passport = passport
            conversations[i].updatedAt = Date()
        }
        lastTask = AssistantTaskInfo(conversationID: convID, userRequest: text,
            interpretedIntent: mode.title, selectedMode: mode.rawValue, selectedModel: modelName,
            executionLocation: location, currentState: presence.rawValue, steps: steps,
            result: String(answer.prefix(200)), error: errorText,
            sourceReferences: sources, toolEvents: tools)
        busy = false
        if presence != .partial { presence = errorText.isEmpty ? .done : .partial }
        presenceDetail = location == "cloud" ? "Ответ модели \(model)"
            : location == "on-device" ? "Ответ Apple на устройстве"
            : location == "local-llm" ? "Ответ \(modelName) офлайн" + (tokPerSec > 0 ? String(format: " · %.1f ток/с", tokPerSec) : "")
            : "Локальный ответ"
        save()
        #if canImport(ActivityKit)
        LiveActivityManager.end(status: "Готово")
        #endif
        if speakAnswers || mode == .voice { speak(answer) }
        // Очередь
        if !queue.isEmpty {
            let next = queue.removeFirst(); queuedCount = queue.count
            start(userText: next.0, attach: next.1, attachName: next.2, mode: next.3, convID: next.4)
        }
    }

    private func finishCancelled(convID: UUID, placeholderID: UUID) {
        if let i = conversations.firstIndex(where: { $0.id == convID }),
           let j = conversations[i].messages.firstIndex(where: { $0.id == placeholderID }),
           conversations[i].messages[j].text.isEmpty {
            conversations[i].messages[j].text = "⏹️ Отменено до первого токена."
        }
        busy = false; presence = .cancelled; save()
    }

    /// Сложность задачи для роутера: длина, режим, ключевые слова.
    func complexity(mode: Mode, text: String) -> Int {
        var score = text.count / 300
        if [.think, .investigation, .deepResearch, .coding, .factCheck, .compare].contains(mode) { score += 3 }
        let low = text.lowercased()
        for kw in ["проанализируй", "сравни", "докажи", "архитектур", "исследуй", "подробно", "код", "ошибк", "почему"] where low.contains(kw) { score += 1 }
        if mode == .fast { score -= 3 }
        return score
    }
    /// Простая задача — малая скачанная модель, сложная — большая/облако.
    func routedLocalModel(mode: Mode, text: String) -> LocalModelInfo {
        let downloaded = LocalCatalog.models.filter { LocalCatalog.isDownloaded($0) }
        guard !downloaded.isEmpty else { return localModel }
        let score = complexity(mode: mode, text: text)
        switch routerRaw {
        case "speed":
            let m = downloaded.min { $0.ramMB < $1.ramMB } ?? localModel
            routerReason = "роутер: скорость → самая лёгкая скачанная"
            return m
        case "quality":
            let m = downloaded.max { $0.ramMB < $1.ramMB } ?? localModel
            routerReason = "роутер: качество → самая большая скачанная"
            return m
        default:
            if score <= 1, let small = downloaded.filter({ $0.ramMB <= 1600 }).max(by: { $0.ramMB < $1.ramMB }) {
                routerReason = "роутер: задача простая (сложность \(score)) → малая модель"
                return small
            }
            if score >= 4, let big = downloaded.max(by: { $0.ramMB < $1.ramMB }), big.ramMB > localModel.ramMB {
                routerReason = "роутер: задача сложная (сложность \(score)) → большая модель"
                return big
            }
            routerReason = "роутер: сложность \(score) → модель по умолчанию"
            return downloaded.contains { $0.id == localModel.id } ? localModel : (downloaded.max { $0.ramMB < $1.ramMB } ?? localModel)
        }
    }
    private func pickEngine(mode: Mode, text: String, hasAttach: Bool = false) -> String {
        let score = complexity(mode: mode, text: text)
        if mode == .offline || routerRaw == "privacy" {
            if localReady { routerReason = "приватность/офлайн → локальная модель, сеть не используется"; return "local" }
            if OnDeviceAI.isAvailable { routerReason = "приватность → Apple на устройстве"; return "apple" }
            routerReason = "приватность, но локальной модели нет → помощник"
            return "helper"
        }
        // Вложение никогда не уходит в заглушку, если есть настоящая модель:
        // скачанная локальная — автоматически, без ручного выбора движка.
        if hasAttach {
            if engineRaw == "cloud" && !apiKey.isEmpty && online { return "cloud" }
            if localReady { routerReason = "вложение → локальная модель автоматически"; return "local" }
            if !apiKey.isEmpty && online { routerReason = "вложение, локальной модели нет → облако"; return "cloud" }
            if OnDeviceAI.isAvailable { return "apple" }
            return "helper"
        }
        switch engineRaw {
        case "cloud": return apiKey.isEmpty ? (localReady ? "local" : "helper") : "cloud"
        case "apple": return OnDeviceAI.isAvailable ? "apple" : (localReady ? "local" : "helper")
        case "local": return localReady ? "local" : "helper"
        case "helper": return localReady ? "local" : "helper"
        default:
            if routerRaw == "quality" && score >= 4 && !apiKey.isEmpty && online {
                routerReason = "роутер: сложная задача (\(score)) + качество → облако"
                return "cloud"
            }
            if routerRaw == "speed" && localReady {
                routerReason = "роутер: скорость → локальная модель без сети"
                return "local"
            }
            if !apiKey.isEmpty && online && score >= 3 {
                routerReason = "роутер: сложность \(score) → облако сильнее локальной"
                return "cloud"
            }
            if localReady { return "local" }
            if !apiKey.isEmpty && online { routerReason = "локальной модели нет → облако"; return "cloud" }
            if OnDeviceAI.isAvailable { return "apple" }
            return "helper"
        }
    }

    private func fallback(text: String, attach: String, mode: Mode, why: String) -> String {
        "⚠️ \(why)\n\nНиже локальный помощник — детерминированные правила, не LLM. Для полноценной локальной модели скачай GGUF в Настройки → Локальная модель.\n\n"
            + LocalAssistant.reply(text: text, attach: attach, mode: mode, sources: [])
    }

    private func callAPIStreaming(system: String, history: [(String, String)], user: String, mode: Mode, temp: Double,
                                  onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/chat/completions") else { throw URLError(.badURL) }
        var msgs: [[String: String]] = [["role": "system", "content": system]]
        for (role, text) in history { msgs.append(["role": role, "content": String(text.prefix(6000))]) }
        msgs.append(["role": "user", "content": String(user.prefix(16000))])
        let body: [String: Any] = ["model": model, "messages": msgs,
                                   "temperature": temp, "stream": true]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"; req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode != 200 {
            var s = ""
            for try await line in bytes.lines { s += line; if s.count > 400 { break } }
            throw NSError(domain: "GosaGPT", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(String(s.prefix(300)))"])
        }
        var full = ""
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let piece = delta["content"] as? String else { continue }
            full += piece
            onPartial(full)
        }
        return full
    }

    // MARK: Вложения
    func attachImage(_ image: UIImage, name: String) {
        presence = .analyzingPhoto; presenceDetail = "OCR на устройстве (Vision)"
        guard let cg = image.cgImage else { return }
        let orientation: CGImagePropertyOrientation
        switch image.imageOrientation {
        case .up: orientation = .up
        case .down: orientation = .down
        case .left: orientation = .left
        case .right: orientation = .right
        case .upMirrored: orientation = .upMirrored
        case .downMirrored: orientation = .downMirrored
        case .leftMirrored: orientation = .leftMirrored
        case .rightMirrored: orientation = .rightMirrored
        @unknown default: orientation = .up
        }
        let request = VNRecognizeTextRequest { [weak self] req, _ in
            let obs = ((req.results as? [VNRecognizedTextObservation]) ?? [])
                .sorted { a, b in
                    // Сверху вниз, затем слева направо (y в Vision — от низа)
                    if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.02 {
                        return a.boundingBox.midY > b.boundingBox.midY
                    }
                    return a.boundingBox.minX < b.boundingBox.minX
                }
            let lines = obs.compactMap { o -> String? in
                guard let c = o.topCandidates(1).first, c.confidence >= 0.35 else { return nil }
                return c.string
            }
            let text = OCRClean.clean(lines.joined(separator: "\n"))
            Task { @MainActor in
                self?.attachmentText = text.isEmpty
                    ? "[На фото читаемого текста OCR не нашёл. Размер: \(Int(image.size.width))×\(Int(image.size.height)). Честно скажи об этом и попроси фото крупнее/чётче, содержимое не выдумывай.]"
                    : text
                self?.attachmentName = name
                self?.presence = .ready
                self?.presenceDetail = text.isEmpty ? "Фото прикреплено, текста не видно"
                    : (self?.localReady == true ? "OCR готов → уйдёт в локальную модель" : "OCR готов")
            }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.012
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([request])
        }
    }

    func attachFile(url: URL) {
        presence = .analyzingDocument
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        if url.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: url) {
            var parts: [String] = []
            for p in 0..<min(doc.pageCount, 50) {
                if let t = doc.page(at: p)?.string, !t.isEmpty { parts.append("[стр. \(p + 1)]\n\(t)") }
            }
            attachmentText = parts.isEmpty ? "[PDF без текстового слоя: \(doc.pageCount) стр.]" : parts.joined(separator: "\n\n")
        } else if let data = try? Data(contentsOf: url), data.count < 2_000_000,
                  let s = String(data: data, encoding: .utf8) {
            attachmentText = s
        } else {
            attachmentText = "[Файл не удалось прочитать как текст/PDF: \(name)]"
        }
        attachmentName = name
        presence = .ready; presenceDetail = "Документ прикреплён"
    }

    func speak(_ text: String) {
        presence = .speaking
        let clean = text.replacingOccurrences(of: "[#*`>]", with: "", options: .regularExpression)
        let u = AVSpeechUtterance(string: String(clean.prefix(1500)))
        u.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        synth.speak(u)
    }
    func stopSpeaking() { synth.stopSpeaking(at: .immediate) }

    func exportText() -> String {
        guard let c = current else { return "" }
        var out = "# \(c.title)\nЭкспорт GosaGPT \(Date())\n\n"
        for m in c.messages where !m.text.isEmpty {
            out += (m.role == "user" ? "## Вы\n" : "## GosaGPT\n") + m.text + "\n"
            if let p = m.passport {
                out += "\n> Паспорт: \(p.model) · \(p.location) · \(p.mode) · \(String(format: "%.1f", p.elapsedSec)) с"
                if !p.sources.isEmpty { out += "\n> Источники: " + p.sources.map(\.url).joined(separator: ", ") }
                out += "\n"
            }
            out += "\n"
        }
        return out
    }
    func clearCache() {
        URLCache.shared.removeAllCachedResponses()
        presenceDetail = "Кэш сети очищен, чаты не тронуты."
    }
    func clearAll() {
        conversations = [Conversation()]; memory = []
        currentID = conversations.first?.id; draft = ""; save()
    }
    var freeStorageMB: Int { Int(LocalCatalog.freeBytes() / 1_000_000) }
}


/// Чистка OCR: статус-бар, время, LTE/батарея, одиночные символы и мусорные строки — вон.
enum OCRClean {
    static func clean(_ raw: String) -> String {
        var out: [String] = []
        for rawLine in raw.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let low = line.lowercased()
            // Статус-бар и системный мусор скриншотов
            if line.range(of: #"^\d{1,2}:\d{2}(\s|$)"#, options: .regularExpression) != nil { continue }
            if ["lte", "5g", "4g", "3g", "wi-fi", "wifi"].contains(low) { continue }
            if line.range(of: #"^\d{1,3}\s*%$"#, options: .regularExpression) != nil { continue }
            if low.hasPrefix("©") && line.count < 12 { continue }
            // Доля букв/цифр: мусорные строки OCR почти без них
            let alnum = line.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
            if alnum == 0 { continue }
            if Double(alnum) / Double(max(line.count, 1)) < 0.45 { continue }
            // Одиночные символы и короткие обрывки без гласных
            if line.count <= 2 { continue }
            if line.count <= 4 && !line.lowercased().contains(where: { "аеёиоуыэюяaeiouy".contains($0) }) { continue }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }
}

/// Честный локальный помощник: детерминированные правила, НЕ языковая модель.
enum LocalAssistant {
    static func reply(text: String, attach: String, mode: Mode, sources: [SourceRef]) -> String {
        let low = text.lowercased()
        if !sources.isEmpty {
            var out = "🔎 Нашёл источники поиском, но без модели не буду делать из них выводы и выдумывать синтез:\n\n"
            for (i, s) in sources.enumerated() {
                out += "[\(i + 1)] \(s.title)\n\(s.url)\n\(s.snippet)\n\n"
            }
            out += "Для разбора подключи облако по ключу или скачай локальную GGUF-модель в Настройках."
            return out
        }
        if !attach.isEmpty {
            let cleaned = OCRClean.clean(attach)
            if cleaned.isEmpty || cleaned.hasPrefix("[На фото") || cleaned.hasPrefix("[PDF без") || cleaned.hasPrefix("[Файл не") {
                return "📎 Вложение получил, но читаемого текста в нём не нашёл.\n\nПришли фото крупнее и чётче (без статус-бара и мелких подписей) — или скачай локальную модель кнопкой под чатом, тогда вложение будет анализироваться автоматически."
            }
            let preview = String(cleaned.prefix(600))
            return "📎 Вложение прочитано (\(cleaned.count) символов).\n\n\(preview)\(cleaned.count > 600 ? "…" : "")\n\n⚠️ Сейчас нет ни одной модели, поэтому смысл не анализирую и не выдумываю. Нажми кнопку «Скачать модель» под чатом — после загрузки вложения сами уйдут в локальную модель и будут разбираться по-настоящему, офлайн."
        }
        if let calc = Calculator.evaluate(text) { return "🧮 \(calc)" }
        if let conv = Converter.evaluate(text) { return "🔄 \(conv)" }
        if low.contains("привет") || low == "hi" || low == "hello" {
            return "Привет! Я GosaGPT. Локально умею: калькулятор, конвертер, память («запомни …»), OCR фото, PDF/TXT, веб-поиск источников, экспорт. Для полноценных ответов: скачай локальную модель в Настройки → Локальная модель (работает офлайн, без Apple Intelligence) или добавь ключ API."
        }
        if low.hasPrefix("запомни") { return "🧠 Запомнил локально. Посмотреть и удалить: вкладка «Память»." }
        if low.contains("что ты умеешь") || low.contains("помощь") || low == "help" {
            return "Режимы: \(Mode.allCases.map(\.rawValue).joined(separator: ", ")).\nЛокально: калькулятор, конвертер, память, OCR, PDF/TXT, голос, поиск источников, экспорт.\nМодели: локальная GGUF (llama.cpp, офлайн), Apple Foundation Models если доступна, облако по ключу. Статус и паспорт ответа честно показывают, где считалось."
        }
        if mode.needsWeb {
            return "🌐 Поиск не дал источников, и я не буду придумывать ссылки. Проверь сеть или переформулируй запрос; для актуальных фактов смотри официальные источники."
        }
        return "Локальный помощник (не LLM) не может полноценно ответить на это без модели.\n\nЧто могу сейчас: посчитать, сконвертировать, запомнить факт, прочитать фото/PDF, найти источники, экспортировать чат.\nДля умных ответов офлайн: Настройки → Локальная модель → скачай Qwen2.5 1.5B. Или добавь ключ API для облака."
    }
}

enum Calculator {
    static func evaluate(_ text: String) -> String? {
        let allowed = CharacterSet(charactersIn: "0123456789+-*/().,% ")
        let cleaned = text.lowercased()
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "сколько будет", with: "")
            .replacingOccurrences(of: "посчитай", with: "")
            .replacingOccurrences(of: "вычисли", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard cleaned.count >= 3, cleaned.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              cleaned.contains(where: { "+-*/%".contains($0) }) else { return nil }
        // NSExpression с делением на ноль может бросить ObjC-исключение — проверяем заранее
        if cleaned.contains("/0") && !cleaned.contains("/0.") { return "\(cleaned) — деление на ноль невозможно" }
        let expr = NSExpression(format: cleaned.replacingOccurrences(of: "%", with: "/100*"))
        guard let v = expr.expressionValue(with: nil, context: nil) as? NSNumber else { return nil }
        return "\(cleaned) = \(v.stringValue)"
    }
}

enum Converter {
    static func evaluate(_ text: String) -> String? {
        let low = text.lowercased().replacingOccurrences(of: ",", with: ".")
        let nums = low.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
        guard let v = nums.first else { return nil }
        func f(_ x: Double) -> String { String(format: "%g", x) }
        if low.contains("км") && (low.contains("мил") || low.contains("mile")) { return "\(f(v)) км = \(f(v * 0.621371)) миль" }
        if low.contains("мил") && low.contains("км") { return "\(f(v)) миль = \(f(v * 1.60934)) км" }
        if low.contains("кг") && (low.contains("фунт") || low.contains("lb")) { return "\(f(v)) кг = \(f(v * 2.20462)) фунтов" }
        if low.contains("°c") || low.contains("цельс") { return "\(f(v)) °C = \(f(v * 9 / 5 + 32)) °F" }
        if low.contains("°f") || low.contains("фаренг") { return "\(f(v)) °F = \(f((v - 32) * 5 / 9)) °C" }
        if low.contains("мб") && low.contains("гб") { return "\(f(v)) МБ = \(f(v / 1024)) ГБ" }
        if low.contains("гб") && low.contains("мб") { return "\(f(v)) ГБ = \(f(v * 1024)) МБ" }
        return nil
    }
}
