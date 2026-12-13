import Foundation

/// 🧠 LinovaBrain — перенос локального ИИ LinovaVM (CrashDoctor + LocalAssistant)
/// в GosaGPT как дополнительный слой иерархии. Честно: НЕ LLM.
/// Что перенесено из LinovaVM:
/// - Q-обучение: таблица Q[состояние][действие], награда за успех/провал,
///   затухание весов фидбека (как в CrashDoctor);
/// - EMA-статистика: скорость/успех каждого движка сглаживаются экспоненциально;
/// - диагностика ошибок по классам с рангом (как классы CrashDoctor):
///   нет модели, мало места, сеть, память/jetsam, OCR-мусор, пустой ответ;
/// - персональный гайд: учится на истории пользователя и подсказывает
///   следующий шаг одной строкой, без советов-лекций.
/// Слой сидит между анализатором и роутером: подсказывает движок по опыту,
/// после ответа записывает исход и обновляет Q/EMA. Данные только локально.
enum LinovaBrain {
    private static let key = "linovaBrain.v1"

    struct State: Codable {
        var q: [String: [String: Double]] = [:]        // состояние -> движок -> Q
        var emaSuccess: [String: Double] = [:]          // движок -> EMA успеха 0...1
        var emaTokPerSec: [String: Double] = [:]        // движок -> EMA скорости
        var runs: [String: Int] = [:]
        var errorCounts: [String: Int] = [:]            // класс ошибки -> счётчик
        var lastErrorClass: String = ""
        var totalRuns: Int = 0
    }

    static func load() -> State {
        guard let d = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(State.self, from: d) else { return State() }
        return s
    }
    private static func save(_ s: State) {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// Состояние для Q-таблицы: сложность × вложение × сеть.
    static func stateKey(complexity: Int, hasAttach: Bool, online: Bool) -> String {
        let bucket = complexity <= 1 ? "easy" : complexity <= 4 ? "mid" : complexity <= 7 ? "hard" : "max"
        return "\(bucket)|\(hasAttach ? "attach" : "text")|\(online ? "online" : "offline")"
    }

    /// Подсказка роутеру по опыту: лучший движок для этого состояния,
    /// если данных хватает. nil — опыта мало, решает обычный роутер.
    static func hint(complexity: Int, hasAttach: Bool, online: Bool) -> (engine: String, note: String)? {
        let s = load()
        let k = stateKey(complexity: complexity, hasAttach: hasAttach, online: online)
        guard let row = s.q[k], let best = row.max(by: { $0.value < $1.value }),
              (s.runs[best.key] ?? 0) >= 3, best.value > 0.15 else { return nil }
        let ema = s.emaSuccess[best.key] ?? 0
        return (best.key, "🧠 LinovaBrain: по опыту (\(s.runs[best.key] ?? 0) запусков, успех \(Int(ema * 100))%) для таких задач лучше \(best.key)")
    }

    /// Диагностика ошибки по классам CrashDoctor: класс + ранг + одна строка сути.
    static func diagnose(_ error: String) -> (cls: String, rank: Int, line: String)? {
        let e = error.lowercased()
        if e.isEmpty { return nil }
        if e.contains("couldn't be moved") || e.contains("models") && e.contains("exist") {
            return ("downloadMove", 97, "временный файл загрузки умер до сохранения — сохранять синхронно в делегате")
        }
        if e.contains("no space") || e.contains("места") || e.contains("storage") {
            return ("storage", 90, "не хватило места на диске для модели")
        }
        if e.contains("memory") || e.contains("jetsam") || e.contains("killed") {
            return ("memory", 95, "iOS убила процесс по памяти — модель слишком большая для RAM")
        }
        if e.contains("network") || e.contains("internet") || e.contains("offline") || e.contains("timed out") {
            return ("network", 70, "сеть недоступна или тайм-аут")
        }
        if e.contains("empty") || e.contains("пуст") {
            return ("emptyAnswer", 60, "модель вернула пустой ответ")
        }
        if e.contains("ocr") || e.contains("вложен") {
            return ("ocr", 65, "вложение прочиталось плохо — нужно фото крупнее/чётче")
        }
        if e.contains("model") || e.contains("модел") {
            return ("noModel", 85, "модель не скачана или не загрузилась")
        }
        return ("unknown", 10, "неизвестная ошибка: \(String(error.prefix(120)))")
    }

    /// Запись исхода: Q-обновление + EMA + счётчики ошибок. Награда:
    /// успех +1, слабый ответ +0.2, ошибка -1; скорость даёт малый бонус.
    static func record(complexity: Int, hasAttach: Bool, online: Bool,
                       engine: String, success: Bool, weak: Bool,
                       tokPerSec: Double, error: String) {
        var s = load()
        let k = stateKey(complexity: complexity, hasAttach: hasAttach, online: online)
        var reward = success ? (weak ? 0.2 : 1.0) : -1.0
        if tokPerSec > 20 { reward += 0.1 }
        // Q-learning: Q += alpha * (reward + gamma*maxQ' - Q), alpha затухает с опытом
        let runs = s.runs[engine] ?? 0
        let alpha = max(0.05, 0.4 / (1.0 + Double(runs) / 10.0))
        var row = s.q[k] ?? [:]
        let old = row[engine] ?? 0
        let maxNext = row.values.max() ?? 0
        row[engine] = old + alpha * (reward + 0.5 * maxNext - old)
        // Затухание весов фидбека (как в LinovaVM): старые Q медленно тают к нулю
        for key2 in row.keys where key2 != engine { row[key2] = (row[key2] ?? 0) * 0.98 }
        s.q[k] = row
        // EMA успеха и скорости
        let a = 0.25
        s.emaSuccess[engine] = (s.emaSuccess[engine] ?? (success ? 1 : 0)) * (1 - a) + (success ? 1 : 0) * a
        if tokPerSec > 0 {
            s.emaTokPerSec[engine] = (s.emaTokPerSec[engine] ?? tokPerSec) * (1 - a) + tokPerSec * a
        }
        s.runs[engine] = runs + 1
        s.totalRuns += 1
        if let d = diagnose(error) {
            s.errorCounts[d.cls, default: 0] += 1
            s.lastErrorClass = d.cls
        }
        save(s)
    }

    /// Персональный гайд одной строкой по накопленному опыту (как в LinovaVM:
    /// минималистично, без лекций). nil — сказать нечего.
    static func personalGuide() -> String? {
        let s = load()
        guard s.totalRuns >= 3 else { return nil }
        if let top = s.errorCounts.max(by: { $0.value < $1.value }), top.value >= 2 {
            switch top.key {
            case "memory": return "🧠 LinovaBrain: дважды вылет по памяти — бери модель меньше или закрой тяжёлые приложения."
            case "storage": return "🧠 LinovaBrain: упирались в место на диске — освободи пару ГБ перед большой моделью."
            case "network": return "🧠 LinovaBrain: сеть подводила — локальная модель работает офлайн."
            case "noModel": return "🧠 LinovaBrain: модель не была готова — скачай Qwen3-4B один раз, дальше офлайн."
            case "emptyAnswer": return "🧠 LinovaBrain: модель давала пустые ответы — короче запрос или модель больше."
            default: break
            }
        }
        if let best = s.emaSuccess.max(by: { $0.value < $1.value }), best.value > 0.8,
           (s.runs[best.key] ?? 0) >= 5 {
            return "🧠 LinovaBrain: \(best.key) у тебя стабильнее всего (\(Int(best.value * 100))% успеха)."
        }
        return nil
    }

    static var summary: String {
        let s = load()
        guard s.totalRuns > 0 else { return "🧠 LinovaBrain (из LinovaVM): опыта пока нет, учится на твоих запросах. Не LLM — Q-обучение + EMA + диагностика." }
        let engines = s.runs.sorted { $0.value > $1.value }
            .map { "\($0.key): \($0.value) зап., успех \(Int((s.emaSuccess[$0.key] ?? 0) * 100))%" }
            .joined(separator: " · ")
        return "🧠 LinovaBrain (из LinovaVM): \(s.totalRuns) запусков · \(engines)"
    }
}
