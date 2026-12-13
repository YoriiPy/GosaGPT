import Foundation
import Security
import Vision
import PDFKit
import AVFoundation
import Speech
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Реальное ИИ-ядро Apple на устройстве (iOS 26+, Apple Intelligence).
/// Не эвристика: системная языковая модель, если доступна на этом iPhone.
enum OnDeviceAI {
    static var statusText: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Apple Foundation Models: доступна на устройстве"
            case .unavailable(let reason): return "Apple Foundation Models: недоступна (\(reason))"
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
            let response = try await session.respond(to: prompt)
            return response.content
        }
        #endif
        throw NSError(domain: "GosaGPT", code: -1,
                      userInfo: [NSLocalizedDescriptionKey: statusText])
    }
}

enum Keychain {
    static func save(_ value: String, key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        if value.isEmpty { return }
        var add = query
        add[kSecValueData as String] = data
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

@MainActor
final class Store: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var currentID: UUID?
    @Published var presence: Presence = .ready
    @Published var presenceDetail: String = ""
    @Published var steps: [Step] = []
    @Published var memory: [MemoryFact] = []
    @Published var draft: String = ""
    @Published var attachmentText: String = ""
    @Published var attachmentName: String = ""
    @Published var busy = false
    @Published var lastTask: AssistantTaskInfo?

    // Настройки (ключ только в Keychain)
    @Published var baseURL: String { didSet { UserDefaults.standard.set(baseURL, forKey: "baseURL") } }
    @Published var model: String { didSet { UserDefaults.standard.set(model, forKey: "model") } }
    @Published var apiKey: String { didSet { Keychain.save(apiKey, key: "apiKey") } }
    @Published var themeRaw: String { didSet { UserDefaults.standard.set(themeRaw, forKey: "theme") } }
    @Published var memoryEnabled: Bool { didSet { UserDefaults.standard.set(memoryEnabled, forKey: "memoryEnabled") } }
    @Published var speakAnswers: Bool { didSet { UserDefaults.standard.set(speakAnswers, forKey: "speak") } }

    private var workTask: Task<Void, Never>?
    private let synth = AVSpeechSynthesizer()

    init() {
        baseURL = UserDefaults.standard.string(forKey: "baseURL") ?? "https://api.openai.com/v1"
        model = UserDefaults.standard.string(forKey: "model") ?? "gpt-4o-mini"
        apiKey = Keychain.load(key: "apiKey")
        themeRaw = UserDefaults.standard.string(forKey: "theme") ?? "system"
        memoryEnabled = UserDefaults.standard.object(forKey: "memoryEnabled") as? Bool ?? true
        speakAnswers = UserDefaults.standard.bool(forKey: "speak")
        load()
        if conversations.isEmpty { newChat() }
        currentID = conversations.first?.id
    }

    var current: Conversation? { conversations.first { $0.id == currentID } }
    var currentIndex: Int? { conversations.firstIndex { $0.id == currentID } }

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

    func newChat() {
        let c = Conversation()
        conversations.insert(c, at: 0)
        currentID = c.id
        save()
    }
    func deleteChat(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        if conversations.isEmpty { newChat() } else if currentID == id { currentID = conversations.first?.id }
        save()
    }
    func setMode(_ m: Mode) {
        guard let i = currentIndex else { return }
        conversations[i].modeRaw = m.rawValue
        save()
    }

    func cancel() {
        workTask?.cancel()
        busy = false
        presence = .cancelled
        presenceDetail = "Работа остановлена, уже полученное сохранено."
    }

    private func setStep(_ idx: Int, _ status: String, _ summary: String = "") {
        guard steps.indices.contains(idx) else { return }
        steps[idx].status = status
        if status == "выполняется" { steps[idx].startedAt = Date() }
        if status == "завершён" || status == "ошибка" { steps[idx].finishedAt = Date() }
        if !summary.isEmpty { steps[idx].summary = summary }
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachmentText.isEmpty, let i = currentIndex, !busy else { return }
        draft = ""
        let mode = conversations[i].mode
        let attach = attachmentText
        let attachName = attachmentName
        attachmentText = ""; attachmentName = ""
        let userText = attach.isEmpty ? text : (text.isEmpty ? "Проанализируй вложение" : text)
        conversations[i].messages.append(ChatMessage(role: "user", text: userText,
            attachmentName: attachName.isEmpty ? nil : attachName, mode: mode.rawValue))
        if conversations[i].title == "Новый чат" { conversations[i].title = String(userText.prefix(40)) }
        conversations[i].updatedAt = Date()
        save()
        busy = true
        steps = [Step(title: "Понять запрос"), Step(title: "Память и контекст"),
                 Step(title: attach.isEmpty ? "Модель / локальная обработка" : "Вложение + модель"),
                 Step(title: "Проверка и ответ")]
        let convID = conversations[i].id
        workTask = Task { await run(text: userText, attach: attach, mode: mode, convID: convID) }
    }

    private func run(text: String, attach: String, mode: Mode, convID: UUID) async {
        presence = .understanding; presenceDetail = "Режим: \(mode.title)"
        setStep(0, "выполняется")
        // Явная память: «запомни …»
        let low = text.lowercased()
        if memoryEnabled, low.hasPrefix("запомни") {
            let fact = String(text.dropFirst("запомни".count)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            if !fact.isEmpty { memory.append(MemoryFact(text: fact)); save() }
        }
        setStep(0, "завершён", "намерение определено")
        presence = .searchingMemory; setStep(1, "выполняется")
        let relevant = memoryEnabled ? memory.filter { fact in
            fact.text.lowercased().split(separator: " ").contains { $0.count > 3 && low.contains($0) }
        }.prefix(5) : []
        setStep(1, "завершён", relevant.isEmpty ? "релевантной памяти нет" : "найдено фактов: \(relevant.count)")
        setStep(2, "выполняется")

        let useCloud = mode != .offline && !apiKey.isEmpty
        var answer = ""
        var location = "local"
        var errorText = ""
        if !useCloud && OnDeviceAI.isAvailable {
            // Реальная модель Apple на устройстве — приоритет офлайн/без ключа
            presence = .localProcessing
            presenceDetail = "Apple Foundation Models на устройстве"
            do {
                let prompt = attach.isEmpty ? text
                    : "Вложение:\n\(String(attach.prefix(8000)))\n\nЗапрос: \(text)"
                answer = try await OnDeviceAI.reply(prompt: prompt, instructions: mode.systemPrompt)
                location = "on-device"
            } catch {
                if Task.isCancelled { return }
                errorText = error.localizedDescription
                answer = LocalAssistant.reply(text: text, attach: attach, mode: mode)
            }
        } else if useCloud {
            presence = .callingModel
            presenceDetail = "\(model) · облако · данные уйдут провайдеру"
            do {
                answer = try await callAPI(text: text, attach: attach, mode: mode, facts: Array(relevant), convID: convID)
                location = "cloud"
            } catch {
                if Task.isCancelled { return }
                errorText = error.localizedDescription
                presence = .error; presenceDetail = errorText
                answer = "⚠️ Облачная модель недоступна: \(errorText)\n\nЛокальный ответ ниже — это детерминированный помощник, не LLM.\n\n" + LocalAssistant.reply(text: text, attach: attach, mode: mode)
                location = "local"
            }
        } else {
            presence = mode == .offline ? .offline : .localProcessing
            presenceDetail = apiKey.isEmpty && mode != .offline
                ? "Ключ API не задан и модель Apple недоступна — локальный помощник (не LLM)."
                : "Локальный помощник, не LLM"
            answer = LocalAssistant.reply(text: text, attach: attach, mode: mode)
        }
        if Task.isCancelled { return }
        setStep(2, errorText.isEmpty ? "завершён" : "ошибка", location == "cloud" ? model : location == "on-device" ? "Apple Foundation Models" : "локально")
        setStep(3, "выполняется")
        // Проверка: пустой ответ не выдаём за готовый
        if answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            answer = "⚠️ Модель вернула пустой ответ. Попробуй ещё раз или смени модель в Настройках."
            presence = .partial
        }
        setStep(3, "завершён")
        if let idx = conversations.firstIndex(where: { $0.id == convID }) {
            conversations[idx].messages.append(ChatMessage(role: "assistant", text: answer, mode: mode.rawValue, location: location))
            conversations[idx].updatedAt = Date()
        }
        lastTask = AssistantTaskInfo(conversationID: convID, userRequest: text, selectedMode: mode.rawValue,
            selectedModel: location == "cloud" ? model : location == "on-device" ? "Apple Foundation Models" : "local-assistant", executionLocation: location,
            currentState: presence.rawValue, steps: steps, result: String(answer.prefix(200)), error: errorText)
        busy = false
        if presence != .error && presence != .partial { presence = .done }
        presenceDetail = location == "cloud" ? "Ответ модели \(model)" : location == "on-device" ? "Ответ Apple Foundation Models на устройстве" : "Локальный ответ"
        save()
        if speakAnswers || mode == .voice { speak(answer) }
    }

    private func callAPI(text: String, attach: String, mode: Mode, facts: [MemoryFact], convID: UUID) async throws -> String {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/chat/completions") else { throw URLError(.badURL) }
        var msgs: [[String: String]] = [["role": "system", "content": mode.systemPrompt]]
        if !facts.isEmpty {
            msgs.append(["role": "system", "content": "Известные факты о пользователе: " + facts.map(\.text).joined(separator: "; ")])
        }
        if let conv = conversations.first(where: { $0.id == convID }) {
            for m in conv.messages.suffix(20) where m.role == "user" || m.role == "assistant" {
                msgs.append(["role": m.role, "content": String(m.text.prefix(6000))])
            }
        }
        if !attach.isEmpty {
            msgs.append(["role": "user", "content": "Вложение (OCR/текст документа):\n" + String(attach.prefix(12000)) + "\n\nЗапрос: " + text])
        }
        let body: [String: Any] = ["model": model, "messages": msgs, "temperature": mode == .fast ? 0.2 : 0.7]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode != 200 {
            let s = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "GosaGPT", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(String(s.prefix(300)))"])
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choices = json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        return (message?["content"] as? String) ?? ""
    }

    // MARK: Вложения
    func attachImage(_ image: UIImage, name: String) {
        presence = .analyzingPhoto; presenceDetail = "OCR на устройстве (Vision)"
        guard let cg = image.cgImage else { return }
        let request = VNRecognizeTextRequest { [weak self] req, _ in
            let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
            let text = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            Task { @MainActor in
                self?.attachmentText = text.isEmpty ? "[На фото текст OCR не найден. Размер: \(Int(image.size.width))×\(Int(image.size.height))]" : text
                self?.attachmentName = name
                self?.presence = .ready; self?.presenceDetail = "Фото прикреплено, OCR готов"
            }
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = true
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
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
        let u = AVSpeechUtterance(string: String(text.prefix(1500)))
        u.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        synth.speak(u)
    }
    func stopSpeaking() { synth.stopSpeaking(at: .immediate) }

    func exportText() -> String {
        guard let c = current else { return "" }
        var out = "# \(c.title)\nЭкспорт GosaGPT \(Date())\n\n"
        for m in c.messages { out += (m.role == "user" ? "## Вы\n" : "## GosaGPT\n") + m.text + "\n\n" }
        return out
    }
    func clearAll() {
        conversations = []; memory = []; newChat(); save()
    }
}

/// Честный локальный помощник: детерминированные правила, НЕ языковая модель.
enum LocalAssistant {
    static func reply(text: String, attach: String, mode: Mode) -> String {
        let low = text.lowercased()
        if !attach.isEmpty {
            let lines = attach.split(separator: "\n").count
            return "📄 Вложение прочитано локально (\(attach.count) символов, \(lines) строк).\n\nНачало:\n\(String(attach.prefix(1200)))\n\nДля глубокого анализа подключи модель в Настройках (ключ OpenAI-совместимого API) — локальный помощник не LLM и смысл документа не выдумывает."
        }
        if let calc = Calculator.evaluate(text) { return "🧮 \(calc)" }
        if low.contains("привет") || low == "hi" || low == "hello" {
            return "Привет, Гасан! Я GosaGPT. Локально умею: калькулятор, память («запомни …»), OCR фото, чтение PDF/TXT, экспорт. Для полноценных ответов добавь ключ API в Настройках — тогда заработает облачная модель во всех режимах."
        }
        if low.hasPrefix("запомни") { return "🧠 Запомнил локально. Посмотреть и удалить: вкладка «Память»." }
        if low.contains("что ты умеешь") || low.contains("помощь") || low == "help" {
            return "Режимы: AUTO, FAST, THINK, WEB, VISION, DOCUMENTS, CODING, LEARN, WRITER, TRANSLATOR, VOICE, OFFLINE.\nЛокально: калькулятор (например «2+2*3»), память, OCR, PDF/TXT, голос, экспорт.\nС ключом API: полноценная модель, честный статус облако/локально, план этапов без фальшивых процентов."
        }
        if mode == .web {
            return "🌐 В локальном режиме поиска в интернете нет, и я не буду придумывать источники. Подключи ключ API в Настройках; для актуальных фактов проверяй официальные источники."
        }
        return "Локальный помощник (не LLM) не может полноценно ответить на это без модели.\n\nЧто могу сейчас: посчитать, запомнить факт («запомни …»), прочитать фото/PDF, экспортировать чат.\nДля умных ответов: Настройки → ключ OpenAI-совместимого API (хранится в Keychain, в приложение не встроен)."
    }
}

enum Calculator {
    static func evaluate(_ text: String) -> String? {
        let allowed = CharacterSet(charactersIn: "0123456789+-*/().,% ")
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "сколько будет", with: "")
            .replacingOccurrences(of: "посчитай", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard cleaned.count >= 3, cleaned.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              cleaned.contains(where: { "+-*/%".contains($0) }) else { return nil }
        let expr = NSExpression(format: cleaned.replacingOccurrences(of: "%", with: "/100*"))
        guard let v = expr.expressionValue(with: nil, context: nil) as? NSNumber else { return nil }
        return "\(cleaned) = \(v.stringValue)"
    }
}
