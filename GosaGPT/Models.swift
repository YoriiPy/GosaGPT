import Foundation

enum Mode: String, CaseIterable, Codable, Identifiable {
    case auto = "AUTO", fast = "FAST", think = "THINK", web = "WEB", vision = "VISION"
    case documents = "DOCUMENTS", coding = "CODING", learn = "LEARN", writer = "WRITER"
    case translator = "TRANSLATOR", voice = "VOICE", offline = "OFFLINE"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Авто"
        case .fast: return "Быстрый"
        case .think: return "Думать"
        case .web: return "Веб"
        case .vision: return "Фото"
        case .documents: return "Документы"
        case .coding: return "Код"
        case .learn: return "Учиться"
        case .writer: return "Писать"
        case .translator: return "Перевод"
        case .voice: return "Голос"
        case .offline: return "Офлайн"
        }
    }
    var icon: String {
        switch self {
        case .auto: return "sparkles"
        case .fast: return "bolt.fill"
        case .think: return "brain"
        case .web: return "globe"
        case .vision: return "photo"
        case .documents: return "doc.text"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .learn: return "graduationcap"
        case .writer: return "pencil.line"
        case .translator: return "character.bubble"
        case .voice: return "waveform"
        case .offline: return "wifi.slash"
        }
    }
    var systemPrompt: String {
        switch self {
        case .auto: return "Ты GosaGPT. Понимай цель, отвечай по-русски, честно обозначай неопределённость, не придумывай факты и ссылки."
        case .fast: return "Отвечай коротко и по делу, без лишних этапов."
        case .think: return "Разбери задачу структурированно: цель, варианты, риски, вывод."
        case .web: return "Вопрос может требовать актуальных данных. Если у тебя нет доступа к поиску в этом запросе — честно скажи об этом и не придумывай источники."
        case .vision: return "Анализируй только то, что видно на изображении/OCR. Отделяй наблюдаемое от предположений."
        case .documents: return "Работай с документом: резюме, ключевые факты, цитаты с указанием места, что неизвестно."
        case .coding: return "Ты старший разработчик. Давай рабочий код, объясняй кратко, указывай риски и тесты."
        case .learn: return "Учи постепенно: простое объяснение, пример, проверка понимания одним вопросом."
        case .writer: return "Помогай писать и редактировать, сохраняй смысл и тон автора."
        case .translator: return "Переводи с сохранением смысла и форматирования. Если язык не указан — на русский, если исходник русский — на английский."
        case .voice: return "Отвечай короткими фразами, удобными для озвучивания."
        case .offline: return "Локальный режим."
        }
    }
}

/// Presence System: реальное состояние, без фальшивых процентов.
enum Presence: String, Codable {
    case ready, understanding, planning, searchingMemory, analyzingPhoto, analyzingDocument
    case callingModel, localProcessing, speaking, waitingPermission, cancelled, done, partial, error, offline
    var title: String {
        switch self {
        case .ready: return "Готов"
        case .understanding: return "Понимаю запрос"
        case .planning: return "Строю план"
        case .searchingMemory: return "Ищу в памяти"
        case .analyzingPhoto: return "Анализирую фото (OCR)"
        case .analyzingDocument: return "Читаю документ"
        case .callingModel: return "Запрашиваю модель"
        case .localProcessing: return "Локальная обработка"
        case .speaking: return "Озвучиваю"
        case .waitingPermission: return "Жду разрешения"
        case .cancelled: return "Отменено"
        case .done: return "Готово"
        case .partial: return "Частичный результат"
        case .error: return "Ошибка"
        case .offline: return "Офлайн"
        }
    }
    var icon: String {
        switch self {
        case .ready: return "checkmark.circle"
        case .error: return "exclamationmark.triangle"
        case .cancelled: return "xmark.circle"
        case .offline: return "wifi.slash"
        case .speaking: return "speaker.wave.2"
        default: return "ellipsis.circle"
        }
    }
}

struct Step: Codable, Identifiable {
    var id = UUID()
    var title: String
    var status: String = "ожидает" // ожидает/выполняется/завершён/ошибка/пропущен
    var startedAt: Date?
    var finishedAt: Date?
    var summary: String = ""
}

struct AssistantTaskInfo: Codable, Identifiable {
    var id = UUID()
    var conversationID: UUID
    var userRequest: String
    var selectedMode: String
    var selectedModel: String
    var executionLocation: String // local/cloud
    var currentState: String
    var steps: [Step] = []
    var createdAt = Date()
    var updatedAt = Date()
    var result: String = ""
    var error: String = ""
}

struct ChatMessage: Codable, Identifiable {
    var id = UUID()
    var role: String // user/assistant/system
    var text: String
    var date = Date()
    var attachmentName: String?
    var mode: String?
    var location: String? // local/cloud
}

struct Conversation: Codable, Identifiable {
    var id = UUID()
    var title: String = "Новый чат"
    var messages: [ChatMessage] = []
    var modeRaw: String = Mode.auto.rawValue
    var updatedAt = Date()
    var mode: Mode { Mode(rawValue: modeRaw) ?? .auto }
}

struct MemoryFact: Codable, Identifiable {
    var id = UUID()
    var text: String
    var date = Date()
    var source: String = "явно сказано пользователем"
}
