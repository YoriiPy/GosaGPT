import Foundation
import Metal
#if canImport(CoreML)
import CoreML
#endif
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Мини-анализатор запроса: честно детерминированный (не LLM), работает мгновенно
/// до основной модели. Оценивает, тратить ли силы: сложность, модель, инструменты,
/// бюджет токенов/времени, каскад малая → большая только если надо.
struct AnalysisReport: Codable {
    var intent: String = ""
    var complexity: Int = 0          // 0...10
    var effort: String = ""          // не тратить / малая / средняя / большая
    var recommendedModel: String = ""
    var tools: [String] = []
    var tokenBudget: Int = 512
    var timeBudgetSec: Int = 60
    var cascade: String = ""
    var factual: Bool = false
    var temperature: Double = 0.7
    var plan: [String] = []
    var summary: String {
        "🧭 Анализ: \(intent) · сложность \(complexity)/10 · силы: \(effort) · модель: \(recommendedModel) · бюджет ~\(tokenBudget) ток / \(timeBudgetSec) с · \(cascade)"
    }
}

enum RequestAnalyzer {
    static func analyze(text: String, mode: Mode, hasAttach: Bool,
                        downloaded: [LocalModelInfo], cloudReady: Bool,
                        appleReady: Bool, router: String) -> AnalysisReport {
        let low = text.lowercased()
        var r = AnalysisReport()
        // Намерение
        if low.hasPrefix("запомни") { r.intent = "запомнить факт" }
        else if Calculator.evaluate(text) != nil { r.intent = "вычисление" }
        else if Converter.evaluate(text) != nil { r.intent = "конвертация" }
        else if mode.needsWeb { r.intent = "актуальный факт / исследование" }
        else if mode == .coding || low.contains("код") || low.contains("ошибк") { r.intent = "программирование" }
        else if mode == .translator { r.intent = "перевод" }
        else if hasAttach { r.intent = "анализ вложения" }
        else if text.count < 40 { r.intent = "короткий вопрос" }
        else { r.intent = "общий запрос" }

        var score = min(4, text.count / 250)
        if [.think, .investigation, .deepResearch, .coding, .factCheck, .compare, .critic].contains(mode) { score += 3 }
        for kw in ["проанализируй", "сравни", "докажи", "архитектур", "исследуй", "подробно",
                   "максимально", "почему", "спроектируй", "оптимизируй"] where low.contains(kw) { score += 1 }
        if hasAttach { score += 1 }
        if mode == .fast || r.intent == "вычисление" || r.intent == "конвертация" || r.intent == "запомнить факт" { score = min(score, 1) }
        r.complexity = max(0, min(10, score))
        r.factual = mode.needsWeb || mode == .documents || low.contains("когда") || low.contains("сколько стоит")
            || low.contains("версия") || low.contains("дата") || low.contains("кто")
        r.temperature = r.factual ? 0.15 : (mode == .creative ? 0.9 : 0.6)

        let small = downloaded.filter { $0.ramMB <= 1600 }.max { $0.ramMB < $1.ramMB }
        let big = downloaded.max { $0.ramMB < $1.ramMB }
        switch r.complexity {
        case 0...1:
            r.effort = "не тратить: помощник/малая модель"
            r.tokenBudget = 256; r.timeBudgetSec = 20
            r.recommendedModel = small?.name ?? (appleReady ? "Apple на устройстве" : "локальный помощник")
            r.cascade = "каскад не нужен"
        case 2...4:
            r.effort = "малая"
            r.tokenBudget = 512; r.timeBudgetSec = 60
            r.recommendedModel = big?.name ?? (cloudReady ? "облако" : "локальный помощник")
            r.cascade = "сначала выбранная модель, эскалация только при пустом/неуверенном ответе"
        case 5...7:
            r.effort = "средняя"
            r.tokenBudget = 1024; r.timeBudgetSec = 120
            r.recommendedModel = cloudReady && router != "privacy" ? "облако" : (big?.name ?? "локальный помощник")
            r.cascade = "малая → проверка достаточности → большая/облако если ответ слабый"
        default:
            r.effort = "большая: задача реально сложная"
            r.tokenBudget = 2048; r.timeBudgetSec = 240
            r.recommendedModel = cloudReady && router != "privacy" ? "облако" : (big?.name ?? "локальный помощник")
            r.cascade = "план → инструменты → большая модель → verifier"
        }
        if mode.needsWeb { r.tools.append("веб-поиск") }
        if hasAttach { r.tools.append("OCR/документ") }
        if r.intent == "вычисление" { r.tools.append("калькулятор") }
        r.tools.append("память")
        r.plan = ["Понять: \(r.intent)", "Силы: \(r.effort)",
                  r.tools.isEmpty ? "Инструменты не нужны" : "Инструменты: \(r.tools.joined(separator: ", "))",
                  "Модель: \(r.recommendedModel)", "Проверка: verifier + паспорт"]
        return r
    }

    /// Достаточен ли ответ малой модели, или нужна эскалация по каскаду.
    static func isWeak(_ answer: String, complexity: Int) -> Bool {
        let t = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < 40 { return true }
        let low = t.lowercased()
        let unsure = ["не знаю", "не могу ответить", "недостаточно данных", "как языковая модель",
                      "i don't know", "не уверен"]
        if unsure.contains(where: { low.contains($0) }) && complexity >= 4 { return true }
        if complexity >= 7 && t.count < 400 { return true }
        return false
    }
}

/// Verifier против галлюцинаций: выдуманные ссылки, числа/даты без опоры.
enum Verifier {
    static func hasEmoji(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2500) }
    }

    /// Нарушения жёсткого формата гайда. Непустой список = ответ отклоняется,
    /// модель перегенерирует с указанием нарушений.
    static func styleViolations(answer: String, emoji: Bool, mode: Mode, userText: String) -> [String] {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ["пустой ответ"] }
        var v: [String] = []
        if text.hasPrefix("Конечно") || text.hasPrefix("Отличный вопрос") {
            v.append("запрещённое вступление «Конечно!/Отличный вопрос!»")
        }
        let lowUser = userText.lowercased()
        let codeOnly = text.hasPrefix("```") && text.hasSuffix("```")
        let onlyResult = lowUser.contains("только перевод") || lowUser.contains("только результат") || lowUser.contains("без эмодзи")
        let heavy = ["умер", "смерт", "болезн", "диагноз", "похорон"].contains { lowUser.contains($0) }
        if emoji && !codeOnly && !onlyResult && !heavy && !hasEmoji(text) {
            v.append("нет эмодзи — по гайду обязательны 1–2 в коротком, 2–5 в обычном ответе")
        }
        if text.count > 900 && emoji && !heavy {
            let count = text.unicodeScalars.filter { $0.properties.isEmojiPresentation }.count
            if count < 2 { v.append("длинный ответ почти без эмодзи — нужно по одному на раздел") }
        }
        return v
    }

    /// Пост-обработка стиля — последний рубеж, если перегенерация тоже нарушила.
    /// Возвращает исправленный текст и заметки для паспорта.
    static func enforceStyle(answer: String, emoji: Bool, mode: Mode, userText: String) -> (String, [String]) {
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes: [String] = []
        // Запрещённые вступления из гайда
        for bad in ["Конечно! ", "Конечно, ", "Отличный вопрос! ", "Отличный вопрос. "] where text.hasPrefix(bad) {
            text = String(text.dropFirst(bad.count))
            if let f = text.first { text = f.uppercased() + text.dropFirst() }
            notes.append("убрано вступление «\(bad.trimmingCharacters(in: .whitespaces))»")
            break
        }
        guard emoji else { return (text, notes) }
        let lowUser = userText.lowercased()
        // Чистый код / перевод «только результат» / тяжёлая тема — без навязанных эмодзи
        let codeOnly = text.hasPrefix("```") && text.hasSuffix("```")
        let onlyResult = lowUser.contains("только перевод") || lowUser.contains("только результат") || lowUser.contains("без эмодзи")
        let heavy = ["умер", "смерт", "болезн", "диагноз", "похорон"].contains { lowUser.contains($0) }
        guard !codeOnly, !onlyResult, !heavy, !text.isEmpty else { return (text, notes) }
        if !hasEmoji(text) {
            let low = text.lowercased()
            let mark: String
            if low.contains("ошибк") || low.contains("внимание") || low.contains("осторожно") { mark = "⚠️" }
            else if mode == .coding || low.contains("код") { mark = "💻" }
            else if mode.needsWeb { mark = "🌐" }
            else if low.contains("готово") || low.contains("сделано") { mark = "✅" }
            else if text.count < 120 { mark = "💡" }
            else { mark = "🎯" }
            text = mark + " " + text
            notes.append("модель пропустила эмодзи — verifier добавил \(mark)")
        }
        // Длинный ответ: минимум второй смысловой маркер в конце разделов не навязываем,
        // но если эмодзи ровно один и ответ большой — добавляем итог-маркер.
        if text.count > 900 {
            let count = text.unicodeScalars.filter { $0.properties.isEmojiPresentation }.count
            if count < 2 {
                text += "\n\n✨ Итог выше — главное в начале ответа."
                notes.append("длинный ответ: добавлен итог-маркер")
            }
        }
        return (text, notes)
    }

    static func check(answer: String, sources: [SourceRef], userText: String, attach: String) -> [String] {
        var warnings: [String] = []
        // Ссылки в ответе должны быть среди источников поиска
        let urlPattern = #"https?://[^\s)\]]+"#
        if let re = try? NSRegularExpression(pattern: urlPattern) {
            let ns = answer as NSString
            let found = re.matches(in: answer, range: NSRange(location: 0, length: ns.length))
                .map { ns.substring(with: $0.range).trimmingCharacters(in: CharacterSet(charactersIn: ".,;")) }
            let allowed = Set(sources.map { $0.url })
            let invented = found.filter { !allowed.contains($0) }
            if !invented.isEmpty {
                warnings.append("ссылки не из поиска (возможна выдумка): \(invented.prefix(3).joined(separator: ", "))")
            }
        }
        // Числа/даты: если в ответе много чисел, а опоры в источниках/вложении/запросе нет — флаг
        let support = (sources.map { $0.title + $0.snippet }.joined(separator: " ") + userText + attach)
        let numPattern = #"\b\d{4}\b|\b\d+[.,]\d+\b"#
        if let re = try? NSRegularExpression(pattern: numPattern) {
            let ns = answer as NSString
            let nums = re.matches(in: answer, range: NSRange(location: 0, length: ns.length))
                .map { ns.substring(with: $0.range) }
            let unsupported = nums.filter { !support.contains($0) }
            if unsupported.count >= 3 && sources.isEmpty {
                warnings.append("числа/даты без источника: \(unsupported.prefix(4).joined(separator: ", ")) — проверяй")
            }
        }
        return warnings
    }
}

/// Технологии iPhone 16, реально доступные приложению.
enum DeviceTech {
    static var summary: [String] {
        var out: [String] = []
        if let dev = MTLCreateSystemDefaultDevice() {
            out.append("Metal GPU: \(dev.name) — локальная LLM считает на нём")
        }
        #if canImport(CoreML)
        out.append("Neural Engine / Core ML: compute units \(MLComputeUnits.all.rawValue) доступны для Core ML моделей; GGUF через llama.cpp идёт через Metal, не ANE — честно")
        #endif
        out.append("Vision OCR: на устройстве, ru+en")
        out.append("Speech: распознавание ru-RU + озвучивание")
        out.append(OnDeviceAI.statusText)
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            out.append("Live Activities / Dynamic Island: \(ActivityAuthorizationInfo().areActivitiesEnabled ? "разрешены" : "выключены в настройках")")
        }
        #endif
        return out
    }
}

#if canImport(ActivityKit)
struct GosaActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String
        var detail: String
    }
    var title: String
}

@MainActor
enum LiveActivityManager {
    private static var activity: Activity<GosaActivityAttributes>?
    static func start(status: String, detail: String) {
        guard #available(iOS 16.1, *), ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = GosaActivityAttributes(title: "GosaGPT")
        let state = GosaActivityAttributes.ContentState(status: status, detail: detail)
        if #available(iOS 16.2, *) {
            activity = try? Activity.request(attributes: attrs,
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(600)))
        }
    }
    static func update(status: String, detail: String) {
        guard #available(iOS 16.2, *), let activity else { return }
        Task { await activity.update(ActivityContent(
            state: .init(status: status, detail: detail),
            staleDate: Date().addingTimeInterval(600))) }
    }
    static func end(status: String) {
        guard #available(iOS 16.2, *), let activity else { return }
        Task { await activity.end(ActivityContent(
            state: .init(status: status, detail: ""), staleDate: nil),
            dismissalPolicy: .after(Date().addingTimeInterval(30))) }
        self.activity = nil
    }
}
#endif
