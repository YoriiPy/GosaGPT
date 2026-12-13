import Foundation

enum Mode: String, CaseIterable, Codable, Identifiable {
    case auto = "AUTO", fast = "FAST", think = "THINK", web = "WEB"
    case investigation = "INVESTIGATION", deepResearch = "DEEP RESEARCH"
    case vision = "VISION", documents = "DOCUMENTS", coding = "CODING"
    case learn = "LEARN", writer = "WRITER", translator = "TRANSLATOR"
    case voice = "VOICE", offline = "OFFLINE", compare = "COMPARE"
    case factCheck = "FACT CHECK", planner = "PLANNER", creative = "CREATIVE", critic = "CRITIC"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Авто"; case .fast: return "Быстрый"; case .think: return "Думать"
        case .web: return "Веб"; case .investigation: return "Расследование"
        case .deepResearch: return "Глубокий поиск"; case .vision: return "Фото"
        case .documents: return "Документы"; case .coding: return "Код"; case .learn: return "Учиться"
        case .writer: return "Писать"; case .translator: return "Перевод"; case .voice: return "Голос"
        case .offline: return "Офлайн"; case .compare: return "Сравнить"; case .factCheck: return "Фактчек"
        case .planner: return "План"; case .creative: return "Идеи"; case .critic: return "Критик"
        }
    }
    var icon: String {
        switch self {
        case .auto: return "sparkles"; case .fast: return "bolt.fill"; case .think: return "brain"
        case .web: return "globe"; case .investigation: return "magnifyingglass"
        case .deepResearch: return "text.magnifyingglass"; case .vision: return "photo"
        case .documents: return "doc.text"; case .coding: return "chevron.left.forwardslash.chevron.right"
        case .learn: return "graduationcap"; case .writer: return "pencil.line"
        case .translator: return "character.bubble"; case .voice: return "waveform"
        case .offline: return "wifi.slash"; case .compare: return "scale.3d"
        case .factCheck: return "checkmark.shield"; case .planner: return "list.bullet.clipboard"
        case .creative: return "lightbulb"; case .critic: return "exclamationmark.bubble"
        }
    }
    /// Режим реально меняет инструкцию, инструменты и формат — не декоративная надпись.
    var instruction: String {
        switch self {
        case .auto: return "Сам выбери глубину и способ по сложности задачи."
        case .fast: return "Быстрый ответ без ненужных этапов: суть сразу."
        case .think: return "Структурированный анализ: цель, варианты, риски, вывод, критерии."
        case .web: return "Вопрос может требовать актуальных данных. Опирайся только на переданные источники поиска; если их нет — честно скажи, что поиск не дал результата, и не придумывай ссылки."
        case .investigation: return "Последовательное исследование: разбей вопрос на подвопросы, отдели факты от гипотез, отметь противоречия и что осталось неизвестным."
        case .deepResearch: return "Большой многоисточниковый отчёт: краткий вывод сначала, затем доказательства по источникам, хронология если уместна, противоречия, неизвестное, ограничения."
        case .vision: return "Анализируй только видимое на изображении/OCR. Отделяй наблюдение от предположений, обозначай неопределённость."
        case .documents: return "Работай с документом: резюме, ключевые факты, ссылки на страницы/места, что неизвестно. Не делай вывод по одному фрагменту, если документ больше."
        case .coding: return "Инженерный режим: версии, зависимости, архитектура, асинхронность, безопасность, тесты. Рабочий код в блоке с языком."
        case .learn: return "Учи постепенно: маленькая задача, объяснение, пример, одна проверка понимания."
        case .writer: return "Готовый текст, который можно скопировать. Сохраняй смысл, факты и тон автора."
        case .translator: return "Переводи естественно с сохранением смысла и форматирования. Язык не указан: русский исходник — на английский, иначе на русский."
        case .voice: return "Короткие предложения, удобные для прослушивания. Сначала краткий ответ."
        case .offline: return "Только локальная обработка. Не утверждай, что был интернет или облако."
        case .compare: return "Сравни варианты по одинаковым критериям, таблицей если уместно на телефоне, отметь неизвестные характеристики и дай рекомендацию с причиной."
        case .factCheck: return "Проверь конкретные утверждения: подтверждено / опровергнуто / не удалось проверить, с опорой на переданные источники. Не считай доступность страницы доказательством истинности."
        case .planner: return "Преврати цель в план: этапы, порядок, критерии завершения, риски, первый конкретный шаг."
        case .creative: return "Разнообразные неповторяющиеся идеи, сгруппированные, с приоритетами и сложностью."
        case .critic: return "Конструктивная критика: слабые места, альтернативная гипотеза, проверка на прочность, что усилить. Без спора ради спора."
        }
    }
    var needsWeb: Bool { [.web, .investigation, .deepResearch, .factCheck].contains(self) }
}

/// Presence System: реальное состояние единого источника истины, без фальшивых процентов.
enum Presence: String, Codable {
    case ready, understanding, planning, choosingModel, loadingModel, searchingMemory
    case analyzing, searchingWeb, readingSource, analyzingPhoto, analyzingDocument
    case callingModel, localProcessing, verifying, speaking, waitingPermission
    case paused, cancelling, cancelled, done, partial, error, offline
    var title: String {
        switch self {
        case .ready: return "Готов"; case .understanding: return "Понимаю запрос"
        case .planning: return "Строю план"; case .choosingModel: return "Выбираю модель"
        case .loadingModel: return "Загружаю модель"; case .searchingMemory: return "Ищу в памяти"
        case .analyzing: return "Анализирую"; case .searchingWeb: return "Ищу в интернете"
        case .readingSource: return "Читаю источник"; case .analyzingPhoto: return "Анализирую фото (OCR)"
        case .analyzingDocument: return "Читаю документ"; case .callingModel: return "Запрашиваю модель"
        case .localProcessing: return "Локальная обработка"; case .verifying: return "Проверяю результат"
        case .speaking: return "Озвучиваю"; case .waitingPermission: return "Жду разрешения"
        case .paused: return "Приостановлено"; case .cancelling: return "Отменяю"
        case .cancelled: return "Отменено"; case .done: return "Готово"
        case .partial: return "Частичный результат"; case .error: return "Ошибка"; case .offline: return "Офлайн"
        }
    }
    var icon: String {
        switch self {
        case .ready, .done: return "checkmark.circle"
        case .error: return "exclamationmark.triangle"
        case .cancelled: return "xmark.circle"
        case .offline: return "wifi.slash"
        case .speaking: return "speaker.wave.2"
        case .searchingWeb, .readingSource: return "globe"
        case .loadingModel, .callingModel: return "cpu"
        default: return "ellipsis.circle"
        }
    }
}

struct Step: Codable, Identifiable {
    var id = UUID()
    var title: String
    var status: String = "ожидает"
    var startedAt: Date?
    var finishedAt: Date?
    var summary: String = ""
    var toolName: String = ""
}

struct SourceRef: Codable, Identifiable {
    var id = UUID()
    var title: String
    var url: String
    var snippet: String = ""
}

/// Паспорт ответа: какая модель, где считала, сколько заняло, какие источники.
struct AnswerPassport: Codable {
    var model: String = ""
    var location: String = "" // cloud / on-device / local-llm / local
    var mode: String = ""
    var elapsedSec: Double = 0
    var tokensPerSec: Double = 0
    var sources: [SourceRef] = []
    var tools: [String] = []
    var verified: String = ""
    var unknown: String = ""
    var analysis: String = ""
}

struct AssistantTaskInfo: Codable, Identifiable {
    var id = UUID()
    var conversationID: UUID
    var userRequest: String
    var interpretedIntent: String = ""
    var selectedMode: String
    var selectedModel: String
    var executionLocation: String
    var currentState: String
    var steps: [Step] = []
    var createdAt = Date()
    var updatedAt = Date()
    var result: String = ""
    var partialResult: String = ""
    var error: String = ""
    var sourceReferences: [SourceRef] = []
    var toolEvents: [String] = []
}

struct ChatMessage: Codable, Identifiable {
    var id = UUID()
    var role: String
    var text: String
    var date = Date()
    var attachmentName: String?
    var mode: String?
    var location: String?
    var pinned: Bool = false
    var passport: AnswerPassport?
    // Совместимость со старыми чатами 1.0: новые поля опциональны/со значениями по умолчанию
    enum CodingKeys: String, CodingKey {
        case id, role, text, date, attachmentName, mode, location, pinned, passport
    }
    init(id: UUID = UUID(), role: String, text: String, date: Date = Date(),
         attachmentName: String? = nil, mode: String? = nil, location: String? = nil,
         pinned: Bool = false, passport: AnswerPassport? = nil) {
        self.id = id; self.role = role; self.text = text; self.date = date
        self.attachmentName = attachmentName; self.mode = mode; self.location = location
        self.pinned = pinned; self.passport = passport
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decode(String.self, forKey: .role)
        text = try c.decode(String.self, forKey: .text)
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        attachmentName = try c.decodeIfPresent(String.self, forKey: .attachmentName)
        mode = try c.decodeIfPresent(String.self, forKey: .mode)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        passport = try c.decodeIfPresent(AnswerPassport.self, forKey: .passport)
    }
}

struct Conversation: Codable, Identifiable {
    var id = UUID()
    var title: String = "Новый чат"
    var messages: [ChatMessage] = []
    var modeRaw: String = Mode.auto.rawValue
    var updatedAt = Date()
    var pinned: Bool = false
    var draft: String = ""
    var project: String = ""
    var mode: Mode { Mode(rawValue: modeRaw) ?? .auto }
    enum CodingKeys: String, CodingKey { case id, title, messages, modeRaw, updatedAt, pinned, draft, project }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Новый чат"
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        modeRaw = try c.decodeIfPresent(String.self, forKey: .modeRaw) ?? Mode.auto.rawValue
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        draft = try c.decodeIfPresent(String.self, forKey: .draft) ?? ""
        project = try c.decodeIfPresent(String.self, forKey: .project) ?? ""
    }
}

struct MemoryFact: Codable, Identifiable {
    var id = UUID()
    var text: String
    var date = Date()
    var source: String = "явно сказано пользователем"
    var project: String = ""
}
