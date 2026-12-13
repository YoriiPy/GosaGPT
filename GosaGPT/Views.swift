import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import Speech
import AVFoundation

// MARK: - Liquid Glass helpers (iOS 26 glassEffect, fallback material)

extension View {
    @ViewBuilder func glassCard(corner: CGFloat = 18) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner))
                .overlay(RoundedRectangle(cornerRadius: corner).stroke(.white.opacity(0.18), lineWidth: 0.5))
        }
    }
    @ViewBuilder func glassCapsule(selected: Bool) -> some View {
        if #available(iOS 26.0, *) {
            if selected {
                self.glassEffect(.regular.tint(.accentColor).interactive(), in: Capsule())
            } else {
                self.glassEffect(.regular.interactive(), in: Capsule())
            }
        } else {
            self.background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
        }
    }
}

struct GlassBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo.opacity(0.35), .purple.opacity(0.25), .cyan.opacity(0.22), .clear],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.blue.opacity(0.28)).frame(width: 320).blur(radius: 90).offset(x: -120, y: -260)
            Circle().fill(.purple.opacity(0.30)).frame(width: 280).blur(radius: 90).offset(x: 140, y: 300)
            Circle().fill(.mint.opacity(0.20)).frame(width: 220).blur(radius: 80).offset(x: -140, y: 380)
        }
        .ignoresSafeArea()
    }
}

/// Кнопка «убрать клавиатуру» — везде, где есть ввод.
struct HideKeyboardButton: View {
    var body: some View {
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        } label: {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.title3)
                .padding(8)
        }
        .accessibilityLabel("Убрать клавиатуру")
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        TabView {
            ChatView().tabItem { Label("Чат", systemImage: "bubble.left.and.bubble.right") }
            HistoryView().tabItem { Label("Чаты", systemImage: "list.bullet") }
            ModelsView().tabItem { Label("Модели", systemImage: "cpu") }
            MemoryView().tabItem { Label("Память", systemImage: "brain") }
            SettingsView().tabItem { Label("Настройки", systemImage: "gearshape") }
        }
        .preferredColorScheme(store.themeRaw == "dark" ? .dark : store.themeRaw == "light" ? .light : nil)
    }
}

struct PresenceBar: View {
    @EnvironmentObject var store: Store
    @State private var showSteps = false
    var body: some View {
        if store.presenceDetailLevel != "min" || store.busy {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if store.busy { ProgressView().controlSize(.small) }
                    Image(systemName: store.presence.icon)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.presence.title).font(.subheadline.bold())
                        if !store.presenceDetail.isEmpty && store.presenceDetailLevel != "min" {
                            Text(store.presenceDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer()
                    if store.queuedCount > 0 {
                        Text("очередь: \(store.queuedCount)").font(.caption2).foregroundStyle(.secondary)
                    }
                    if store.busy {
                        Button("Стоп") { store.cancel() }.buttonStyle(.bordered)
                    }
                    if !store.steps.isEmpty {
                        Button(showSteps ? "Скрыть" : "План") { showSteps.toggle() }.font(.caption)
                    }
                }
                if showSteps {
                    ForEach(store.steps) { s in
                        HStack {
                            Image(systemName: s.status == "завершён" ? "checkmark.circle.fill"
                                  : s.status == "ошибка" ? "xmark.circle.fill"
                                  : s.status == "выполняется" ? "arrow.triangle.2.circlepath"
                                  : s.status == "пропущен" ? "minus.circle" : "circle")
                            Text(s.title).font(.caption)
                            Spacer()
                            Text(s.summary.isEmpty ? s.status : s.summary).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Text("Этапы реальные, процент не рисуем: точный прогресс модели неизвестен.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .glassCard(corner: 16)
            .padding(.horizontal)
        }
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    @State private var photo: PhotosPickerItem?
    @State private var showFiles = false
    @State private var showExport = false
    @State private var passportFor: ChatMessage?
    @State private var editFor: ChatMessage?
    @State private var editText = ""
    @FocusState private var inputFocused: Bool
    @StateObject private var modelDownloader = ModelDownloader()

    var body: some View {
        NavigationStack {
            ZStack {
                GlassBackground()
                VStack(spacing: 8) {
                    modePicker
                    PresenceBar()
                    messages
                    if !store.attachmentName.isEmpty {
                        HStack {
                            Image(systemName: "paperclip")
                            Text(store.attachmentName + (store.localReady ? " → локальная модель" : " → нужна модель ниже")).lineLimit(1)
                            Spacer()
                            Button { store.attachmentName = ""; store.attachmentText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                        }
                        .font(.caption).padding(.horizontal, 14).padding(.vertical, 8)
                        .glassCapsule(selected: false)
                        .padding(.horizontal)
                    }
                    modelDownloadBanner
                    inputBar
                }
            }
            .navigationTitle(store.current?.title ?? "GosaGPT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.newChat() } label: { Image(systemName: "square.and.pencil") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showExport = true } label: { Label("Экспорт чата", systemImage: "square.and.arrow.up") }
                        Button { store.regenerate() } label: { Label("Перегенерировать", systemImage: "arrow.clockwise") }
                        Button { store.stopSpeaking() } label: { Label("Стоп озвучивание", systemImage: "speaker.slash") }
                        if let last = store.current?.messages.last(where: { $0.role == "assistant" && !$0.text.isEmpty }) {
                            Button { store.speak(last.text) } label: { Label("Озвучить ответ", systemImage: "speaker.wave.2") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: $showExport) { ShareSheet(items: [store.exportText()]) }
            .sheet(item: $passportFor) { m in PassportView(message: m) }
            .alert("Изменить запрос", isPresented: Binding(get: { editFor != nil }, set: { if !$0 { editFor = nil } })) {
                TextField("Запрос", text: $editText)
                Button("Отправить заново") {
                    if let m = editFor { store.editAndResend(m.id, newText: editText) }
                    editFor = nil
                }
                Button("Отмена", role: .cancel) { editFor = nil }
            }
            .fileImporter(isPresented: $showFiles,
                          allowedContentTypes: [.pdf, .plainText, .text, .data]) { result in
                if let url = try? result.get() { store.attachFile(url: url) }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        store.attachImage(img, name: "Фото")
                    }
                }
            }
        }
    }

    /// Нет ни одной модели — кнопка скачать прямо в чате, без похода в настройки.
    @ViewBuilder private var modelDownloadBanner: some View {
        let noModel = !store.localReady && store.apiKey.isEmpty && !OnDeviceAI.isAvailable
        if noModel || modelDownloader.downloadingID != nil {
            VStack(alignment: .leading, spacing: 6) {
                if modelDownloader.downloadingID != nil {
                    HStack {
                        ProgressView(value: modelDownloader.progress)
                        Text("\(Int(modelDownloader.progress * 100))%").font(.caption.monospacedDigit())
                        Button("Отмена", role: .destructive) { modelDownloader.cancel() }.font(.caption)
                    }
                    Text(modelDownloader.status).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("🧠 Нет модели — вложения и умные ответы не заработают. Скачай локальную, дальше всё офлайн и автоматически.")
                        .font(.caption)
                    HStack(spacing: 8) {
                        Button {
                            let m = LocalCatalog.models.first { $0.id == "qwen3-4b" } ?? LocalCatalog.models[0]
                            store.localModelID = m.id; store.engineRaw = "auto"
                            modelDownloader.download(m)
                        } label: {
                            Label("Скачать Qwen3-4B · 2,5 ГБ · ~3 ГБ RAM", systemImage: "arrow.down.circle.fill")
                                .font(.subheadline.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            let m = LocalCatalog.models.first { $0.id == "qwen15" } ?? LocalCatalog.models[0]
                            store.localModelID = m.id; store.engineRaw = "auto"
                            modelDownloader.download(m)
                        } label: {
                            Text("Лёгкая 1,1 ГБ").font(.caption)
                        }
                        .buttonStyle(.bordered)
                    }
                    if !modelDownloader.status.isEmpty {
                        Text(modelDownloader.status).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .glassCard(corner: 16)
            .padding(.horizontal)
            .onChange(of: modelDownloader.downloadingID) { _, id in
                if id == nil && store.localReady {
                    store.presenceDetail = "✅ Модель готова: вложения теперь сами уходят в локальную модель"
                    store.objectWillChange.send()
                }
            }
        }
    }

    private var modePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Mode.allCases) { m in
                    Button { store.setMode(m) } label: {
                        Label(m.title, systemImage: m.icon)
                            .font(.caption.bold())
                            .padding(.horizontal, 11).padding(.vertical, 8)
                            .glassCapsule(selected: store.current?.mode == m)
                            .foregroundStyle(store.current?.mode == m ? .white : .primary)
                    }
                }
            }
            .padding(.horizontal).padding(.vertical, 2)
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if (store.current?.messages.isEmpty ?? true) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("GosaGPT").font(.largeTitle.bold())
                            Text("Понять → спланировать → выбрать модель → выполнить → проверить → объяснить.")
                                .foregroundStyle(.secondary)
                            Text(engineHint).font(.caption).foregroundStyle(.secondary)
                            ForEach(["Что ты умеешь?", "Посчитай 128*47+900", "Запомни я юзер Ubuntu", "Сравни iPhone 16 и S25 Ultra"], id: \.self) { s in
                                Button { store.draft = s; store.send() } label: {
                                    Text(s).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 8)
                                        .glassCapsule(selected: false)
                                }
                            }
                        }
                        .padding(16)
                        .glassCard(corner: 22)
                    }
                    ForEach(store.current?.messages ?? []) { m in
                        MessageBubble(message: m,
                                      onPassport: { passportFor = m },
                                      onPin: { store.togglePinMessage(m.id) },
                                      onBranch: { store.branch(from: m.id) },
                                      onEdit: { editText = m.text; editFor = m },
                                      onSpeak: { store.speak(m.text) })
                            .id(m.id)
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.current?.messages.last?.text) { _, _ in
                if let last = store.current?.messages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    private var engineHint: String {
        if !store.apiKey.isEmpty { return "Облачная модель подключена: \(store.model)." }
        if store.localReady { return "Локальная модель \(store.localModel.name) готова офлайн, без Apple Intelligence." }
        if OnDeviceAI.isAvailable { return "Работает Apple Foundation Models на устройстве." }
        return "Apple Intelligence недоступна. Скачай локальную модель во вкладке «Модели» — заработает офлайн. Или добавь ключ API в Настройках."
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            PhotosPicker(selection: $photo, matching: .images) {
                Image(systemName: "photo").font(.title3).padding(6)
            }
            Button { showFiles = true } label: { Image(systemName: "doc.badge.plus").font(.title3).padding(6) }
            VoiceButton { text in store.draft = text }
            TextField("Сообщение…", text: $store.draft, axis: .vertical)
                .lineLimit(1...6)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .glassCard(corner: 20)
                .focused($inputFocused)
            HideKeyboardButton()
            Button { store.send() } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .disabled(store.draft.trimmingCharacters(in: .whitespaces).isEmpty && store.attachmentText.isEmpty)
        }
        .padding(.horizontal).padding(.bottom, 8)
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    var onPassport: () -> Void = {}
    var onPin: () -> Void = {}
    var onBranch: () -> Void = {}
    var onEdit: () -> Void = {}
    var onSpeak: () -> Void = {}
    var body: some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 5) {
                if message.pinned {
                    Label("Закреплено", systemImage: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                }
                if let a = message.attachmentName {
                    Label(a, systemImage: "paperclip").font(.caption2).foregroundStyle(.secondary)
                }
                if message.text.isEmpty {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("…").foregroundStyle(.secondary) }
                } else {
                    Text(message.text).textSelection(.enabled)
                }
                if message.role == "assistant" && !message.text.isEmpty {
                    Button(action: onPassport) {
                        Text(locationLabel + (message.mode.map { " · \($0)" } ?? "") + " · паспорт")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if let sources = message.passport?.sources, !sources.isEmpty {
                        ForEach(Array(sources.enumerated()), id: \.element.id) { i, s in
                            if let url = URL(string: s.url) {
                                Link("[\(i + 1)] \(s.title)", destination: url)
                                    .font(.caption2).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background {
                if message.role == "user" {
                    RoundedRectangle(cornerRadius: 18).fill(Color.accentColor.opacity(0.88))
                }
            }
            .modifier(AssistantGlass(isUser: message.role == "user"))
            .foregroundStyle(message.role == "user" ? .white : .primary)
            if message.role != "user" { Spacer(minLength: 36) }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = message.text } label: { Label("Копировать", systemImage: "doc.on.doc") }
            Button(action: onPin) { Label(message.pinned ? "Открепить" : "Закрепить", systemImage: "pin") }
            Button(action: onBranch) { Label("Ветка отсюда", systemImage: "arrow.triangle.branch") }
            if message.role == "user" {
                Button(action: onEdit) { Label("Изменить и отправить", systemImage: "pencil") }
            } else {
                Button(action: onSpeak) { Label("Озвучить", systemImage: "speaker.wave.2") }
                Button(action: onPassport) { Label("Паспорт ответа", systemImage: "doc.badge.gearshape") }
            }
        }
    }
    private var locationLabel: String {
        switch message.location {
        case "cloud": return "☁️ облако"
        case "on-device": return "🧠 Apple на устройстве"
        case "local-llm": return "📱 локальная LLM офлайн"
        default: return "📱 локально"
        }
    }
}

struct AssistantGlass: ViewModifier {
    let isUser: Bool
    func body(content: Content) -> some View {
        if isUser { content } else { content.glassCard(corner: 18) }
    }
}

struct PassportView: View {
    let message: ChatMessage
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            ZStack {
                GlassBackground()
                List {
                    if let p = message.passport {
                        Section("Паспорт ответа") {
                            LabeledContent("Модель", value: p.model)
                            LabeledContent("Где считалось", value: p.location)
                            LabeledContent("Режим", value: p.mode)
                            LabeledContent("Время", value: String(format: "%.1f с", p.elapsedSec))
                            if p.tokensPerSec > 0 {
                                LabeledContent("Скорость", value: String(format: "%.1f ток/с", p.tokensPerSec))
                            }
                            if !p.tools.isEmpty { LabeledContent("Инструменты", value: p.tools.joined(separator: ", ")) }
                            if !p.verified.isEmpty { LabeledContent("Проверка", value: p.verified) }
                            if !p.unknown.isEmpty { LabeledContent("Что неизвестно", value: p.unknown) }
                            if !p.analysis.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Мини-анализатор").font(.caption.bold())
                                    Text(p.analysis).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if !p.sources.isEmpty {
                            Section("Источники (\(p.sources.count))") {
                                ForEach(p.sources) { s in
                                    if let url = URL(string: s.url) {
                                        Link(destination: url) {
                                            VStack(alignment: .leading) {
                                                Text(s.title).font(.subheadline)
                                                Text(s.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                                if !s.snippet.isEmpty { Text(s.snippet).font(.caption).foregroundStyle(.secondary) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        Text("Паспорт есть только у ответов 2.0.").foregroundStyle(.secondary)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Паспорт ответа")
            .toolbar { Button("Готово") { dismiss() } }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    var body: some View {
        NavigationStack {
            ZStack {
                GlassBackground()
                List {
                    ForEach(sorted.filter {
                        query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                            || $0.messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
                    }) { c in
                        Button { store.selectChat(c.id) } label: {
                            VStack(alignment: .leading) {
                                HStack {
                                    if c.pinned { Image(systemName: "pin.fill").font(.caption) }
                                    Text(c.title).font(.headline).lineLimit(1)
                                }
                                Text("\(c.messages.count) сообщений · \(c.mode.title) · \(c.updatedAt.formatted())")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { store.deleteChat(c.id) } label: { Label("Удалить", systemImage: "trash") }
                            Button { store.togglePinChat(c.id) } label: { Label("Закрепить", systemImage: "pin") }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .searchable(text: $query, prompt: "Поиск по чатам")
            .navigationTitle("Чаты")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack { HideKeyboardButton(); Button { store.newChat() } label: { Image(systemName: "plus") } }
                }
            }
        }
    }
    private var sorted: [Conversation] {
        store.conversations.sorted { ($0.pinned ? 1 : 0, $0.updatedAt) > ($1.pinned ? 1 : 0, $1.updatedAt) }
    }
}

struct ModelsView: View {
    @EnvironmentObject var store: Store
    @StateObject private var downloader = ModelDownloader()
    var body: some View {
        NavigationStack {
            ZStack {
                GlassBackground()
                List {
                    Section("Локальная LLM — офлайн, без Apple Intelligence") {
                        Text("llama.cpp + Metal, модель скачивается один раз и работает без интернета и ключа. Размер и RAM видны до загрузки. IPA модель не содержит.")
                            .font(.caption).foregroundStyle(.secondary)
                        if !downloader.status.isEmpty {
                            Text(downloader.status).font(.caption)
                        }
                        if downloader.downloadingID != nil {
                            ProgressView(value: downloader.progress)
                            Button("Отменить загрузку", role: .destructive) { downloader.cancel() }
                        }
                    }
                    ForEach(LocalCatalog.models) { m in
                        Section(m.name) {
                            LabeledContent("Размер", value: m.sizeText)
                            LabeledContent("RAM примерно", value: "\(m.ramMB) МБ")
                            Text(m.note).font(.caption).foregroundStyle(.secondary)
                            if !m.risk.isEmpty { Text(m.risk).font(.caption.bold()).foregroundStyle(.orange) }
                            LabeledContent("Контекст", value: "\(m.context) токенов")
                            if LocalCatalog.isDownloaded(m) {
                                HStack {
                                    Label("Загружена (\(LocalCatalog.downloadedSizeMB(m)) МБ)", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                    Spacer()
                                    if store.localModelID == m.id {
                                        Text("активная").font(.caption.bold())
                                    } else {
                                        Button("Сделать активной") { store.localModelID = m.id }
                                    }
                                }
                                Button("Удалить модель", role: .destructive) {
                                    if store.localModelID == m.id { LlamaEngine.shared.unload() }
                                    downloader.delete(m)
                                }
                            } else {
                                Button {
                                    downloader.download(m)
                                } label: {
                                    Label("Скачать \(m.sizeText)", systemImage: "arrow.down.circle")
                                }
                                .disabled(downloader.downloadingID != nil)
                            }
                        }
                    }
                    Section("Другие ядра") {
                        Text(OnDeviceAI.statusText).font(.caption).foregroundStyle(.secondary)
                        LabeledContent("Облако", value: store.apiKey.isEmpty ? "ключ не задан" : store.model)
                        LabeledContent("llama.cpp слинкован", value: LlamaEngine.shared.isLinked ? "да" : "нет")
                        LabeledContent("Свободно места", value: "\(store.freeStorageMB) МБ")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Модели")
        }
    }
}

struct MemoryView: View {
    @EnvironmentObject var store: Store
    @State private var newFact = ""
    var body: some View {
        NavigationStack {
            ZStack {
                GlassBackground()
                List {
                    Section("Память локальная, только явные факты") {
                        Toggle("Использовать память", isOn: $store.memoryEnabled)
                        HStack {
                            TextField("Новый факт", text: $newFact)
                            HideKeyboardButton()
                            Button("Добавить") {
                                let t = newFact.trimmingCharacters(in: .whitespaces)
                                if !t.isEmpty { store.memory.append(MemoryFact(text: t)); store.save(); newFact = "" }
                            }
                        }
                        Text("Секреты и пароли сюда не сохраняй. Факт добавляется только явно: «запомни …» или вручную.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Факты (\(store.memory.count))") {
                        ForEach(store.memory) { f in
                            VStack(alignment: .leading) {
                                Text(f.text)
                                Text("\(f.date.formatted()) · \(f.source)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { idx in store.memory.remove(atOffsets: idx); store.save() }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Память")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var confirmClear = false
    var body: some View {
        NavigationStack {
            ZStack {
                GlassBackground()
                Form {
                    Section("Движок ответа") {
                        Picker("Приоритет", selection: $store.engineRaw) {
                            Text("Авто").tag("auto")
                            Text("Облако").tag("cloud")
                            Text("Локальная GGUF").tag("local")
                            Text("Apple на устройстве").tag("apple")
                            Text("Только помощник").tag("helper")
                        }
                        Picker("Авто-роутер", selection: $store.routerRaw) {
                            Text("Баланс").tag("balance"); Text("Скорость").tag("speed")
                            Text("Качество").tag("quality"); Text("Приватность").tag("privacy")
                        }
                        Text("Роутер: простая задача → малая скачанная модель, сложная → большая или облако, приватность → только локально. Причина выбора видна в статусе и паспорте. OFFLINE в сеть не ходит никогда.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Облачная модель (OpenAI-совместимый API)") {
                        HStack { TextField("Base URL", text: $store.baseURL).autocorrectionDisabled().textInputAutocapitalization(.never); HideKeyboardButton() }
                        HStack { TextField("Модель", text: $store.model).autocorrectionDisabled().textInputAutocapitalization(.never); HideKeyboardButton() }
                        HStack { SecureField("API-ключ (Keychain)", text: $store.apiKey).autocorrectionDisabled().textInputAutocapitalization(.never); HideKeyboardButton() }
                        Text(store.apiKey.isEmpty
                             ? "Ключа нет. Ключ в приложение не встроен."
                             : "Ключ в Keychain этого iPhone. Запросы уйдут на указанный Base URL.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Генерация") {
                        HStack {
                            Text("Температура \(String(format: "%.1f", store.temperature))")
                            Slider(value: $store.temperature, in: 0...1.2, step: 0.1)
                        }
                        Stepper("Макс. токенов локально: \(store.maxTokens)", value: $store.maxTokens, in: 128...2048, step: 128)
                    }
                    Section("Стиль и поведение") {
                        Picker("Подробность", selection: $store.detailRaw) {
                            Text("Коротко").tag("short"); Text("Обычно").tag("normal"); Text("Максимально подробно").tag("deep")
                        }
                        Toggle("Эмодзи умеренно", isOn: $store.emojiEnabled)
                        Picker("Статусы", selection: $store.presenceDetailLevel) {
                            Text("Минимум").tag("min"); Text("Стандарт").tag("standard"); Text("Подробно").tag("full")
                        }
                        Text("Поведение вшито из гайда: главное в начале, честно о неопределённости, без фальшивых источников и статусов.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Интерфейс") {
                        Picker("Тема", selection: $store.themeRaw) {
                            Text("Системная").tag("system"); Text("Светлая").tag("light"); Text("Тёмная").tag("dark")
                        }
                        Toggle("Озвучивать ответы", isOn: $store.speakAnswers)
                        Text("Liquid Glass на iOS 26, стеклянный material на старых iOS. Кнопка убрать клавиатуру — везде, где ввод.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Статус-центр") {
                        LabeledContent("Состояние", value: store.presence.title)
                        LabeledContent("Сеть", value: store.online ? "онлайн" : "офлайн")
                        LabeledContent("Локальная модель", value: store.localReady ? store.localModel.name : "не загружена")
                        if !store.routerReason.isEmpty { Text(store.routerReason).font(.caption).foregroundStyle(.secondary) }
                        ForEach(DeviceTech.summary, id: \.self) { line in
                            Text(line).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(OnDeviceAI.statusText).font(.caption).foregroundStyle(.secondary)
                        LabeledContent("Чатов", value: "\(store.conversations.count)")
                        LabeledContent("Фактов памяти", value: "\(store.memory.count)")
                        LabeledContent("Свободно места", value: "\(store.freeStorageMB) МБ")
                        LabeledContent("Тепло", value: thermalText)
                        LabeledContent("Батарея", value: batteryText)
                        if let t = store.lastTask {
                            LabeledContent("Последняя задача", value: "\(t.selectedMode) · \(t.executionLocation) · \(t.selectedModel)")
                        }
                    }
                    Section("Приватность и данные") {
                        Text("OCR и PDF — на устройстве. Локальная GGUF — офлайн. В облако уходит текст только с ключом и не в OFFLINE. Веб-поиск — запрос в DuckDuckGo только в веб-режимах.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Очистить кэш сети (чаты не трогать)") { store.clearCache() }
                        Button("Удалить все чаты и память", role: .destructive) { confirmClear = true }
                    }
                    Section("О приложении") {
                        Text("GosaGPT 2.0 · Vault + гайд поведения вшиты · 18 режимов · Presence без фальшивых процентов · паспорт ответа · локальная LLM llama.cpp · Liquid Glass.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Настройки")
            .confirmationDialog("Удалить всё?", isPresented: $confirmClear) {
                Button("Удалить", role: .destructive) { store.clearAll() }
            }
        }
    }
    private var thermalText: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "норма"; case .fair: return "тёплый"
        case .serious: return "горячий"; case .critical: return "критично"
        @unknown default: return "неизвестно"
        }
    }
    private var batteryText: String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? "неизвестно" : "\(Int(level * 100))%"
    }
}

struct VoiceButton: View {
    var onText: (String) -> Void
    @StateObject private var rec = VoiceRecorder()
    var body: some View {
        Button {
            if rec.recording { rec.stop() } else { rec.start(onText: onText) }
        } label: {
            Image(systemName: rec.recording ? "stop.circle.fill" : "mic.circle")
                .font(.title3).padding(6)
                .foregroundStyle(rec.recording ? .red : .accentColor)
        }
        .accessibilityLabel(rec.recording ? "Остановить запись" : "Голосовой ввод")
    }
}

@MainActor
final class VoiceRecorder: ObservableObject {
    @Published var recording = false
    private let engine = AVAudioEngine()
    private var task: SFSpeechRecognitionTask?
    func start(onText: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else { return }
            AVAudioApplication.requestRecordPermission { granted in
                guard granted else { return }
                Task { @MainActor in self?.begin(onText: onText) }
            }
        }
    }
    private func begin(onText: @escaping (String) -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")), recognizer.isAvailable else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch { return }
        recording = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result { onText(result.bestTranscription.formattedString) }
            if error != nil || (result?.isFinal ?? false) { Task { @MainActor in self?.stop() } }
        }
    }
    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
