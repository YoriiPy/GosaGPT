import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import Speech
import AVFoundation

struct RootView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        TabView {
            ChatView()
                .tabItem { Label("Чат", systemImage: "bubble.left.and.bubble.right") }
            HistoryView()
                .tabItem { Label("Чаты", systemImage: "list.bullet") }
            MemoryView()
                .tabItem { Label("Память", systemImage: "brain") }
            SettingsView()
                .tabItem { Label("Настройки", systemImage: "gearshape") }
        }
        .preferredColorScheme(store.themeRaw == "dark" ? .dark : store.themeRaw == "light" ? .light : nil)
    }
}

struct PresenceBar: View {
    @EnvironmentObject var store: Store
    @State private var showSteps = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if store.busy { ProgressView().controlSize(.small) }
                Image(systemName: store.presence.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.presence.title).font(.subheadline.bold())
                    if !store.presenceDetail.isEmpty {
                        Text(store.presenceDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                if store.busy {
                    Button("Стоп") { store.cancel() }.buttonStyle(.bordered)
                }
                if !store.steps.isEmpty {
                    Button(showSteps ? "Скрыть план" : "План") { showSteps.toggle() }.font(.caption)
                }
            }
            if showSteps {
                ForEach(store.steps) { s in
                    HStack {
                        Image(systemName: s.status == "завершён" ? "checkmark.circle.fill"
                              : s.status == "ошибка" ? "xmark.circle.fill"
                              : s.status == "выполняется" ? "arrow.triangle.2.circlepath" : "circle")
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
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }
}

struct ChatView: View {
    @EnvironmentObject var store: Store
    @State private var photo: PhotosPickerItem?
    @State private var showFiles = false
    @State private var showExport = false
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                modePicker
                PresenceBar()
                messages
                if !store.attachmentName.isEmpty {
                    HStack {
                        Image(systemName: "paperclip")
                        Text(store.attachmentName).lineLimit(1)
                        Spacer()
                        Button { store.attachmentName = ""; store.attachmentText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                    }
                    .font(.caption).padding(.horizontal)
                }
                inputBar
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
                        Button { store.stopSpeaking() } label: { Label("Стоп озвучивание", systemImage: "speaker.slash") }
                        if let last = store.current?.messages.last(where: { $0.role == "assistant" }) {
                            Button { store.speak(last.text) } label: { Label("Озвучить ответ", systemImage: "speaker.wave.2") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(isPresented: $showExport) {
                ShareSheet(items: [store.exportText()])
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

    private var modePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Mode.allCases) { m in
                    Button {
                        store.setMode(m)
                    } label: {
                        Label(m.title, systemImage: m.icon)
                            .font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(store.current?.mode == m ? Color.accentColor : Color.secondary.opacity(0.15),
                                        in: Capsule())
                            .foregroundStyle(store.current?.mode == m ? .white : .primary)
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if (store.current?.messages.isEmpty ?? true) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("GosaGPT").font(.largeTitle.bold())
                            Text("Понять → спланировать → выбрать модель → выполнить → проверить → объяснить.")
                                .foregroundStyle(.secondary)
                            Text(store.apiKey.isEmpty
                                 ? (OnDeviceAI.isAvailable ? "Работает Apple Foundation Models на устройстве. Ключ API — для облачной модели." : "Модель Apple недоступна, локальный помощник (не LLM). Добавь ключ API в Настройках.")
                                 : "Облачная модель подключена: \(store.model).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding()
                    }
                    ForEach(store.current?.messages ?? []) { m in
                        MessageBubble(message: m).id(m.id)
                    }
                }
                .padding()
            }
            .onChange(of: store.current?.messages.count) { _, _ in
                if let last = store.current?.messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            PhotosPicker(selection: $photo, matching: .images) {
                Image(systemName: "photo").font(.title3)
            }
            Button { showFiles = true } label: { Image(systemName: "doc.badge.plus").font(.title3) }
            VoiceButton { text in store.draft = text }
            TextField("Сообщение…", text: $store.draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
                .onSubmit { store.send() }
            Button { store.send() } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .disabled(store.busy || (store.draft.trimmingCharacters(in: .whitespaces).isEmpty && store.attachmentText.isEmpty))
        }
        .padding(.horizontal).padding(.bottom, 8)
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    var body: some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                if let a = message.attachmentName {
                    Label(a, systemImage: "paperclip").font(.caption2).foregroundStyle(.secondary)
                }
                Text(message.text).textSelection(.enabled)
                if message.role == "assistant" {
                    Text((message.location == "cloud" ? "☁️ облако" : message.location == "on-device" ? "🧠 Apple на устройстве" : "📱 локально")
                         + (message.mode.map { " · \($0)" } ?? ""))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(message.role == "user" ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(message.role == "user" ? .white : .primary)
            if message.role != "user" { Spacer(minLength: 40) }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = message.text } label: { Label("Копировать", systemImage: "doc.on.doc") }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.conversations.filter {
                    query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                        || $0.messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
                }) { c in
                    Button {
                        store.currentID = c.id
                    } label: {
                        VStack(alignment: .leading) {
                            Text(c.title).font(.headline).lineLimit(1)
                            Text("\(c.messages.count) сообщений · \(c.mode.title)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.deleteChat(c.id) } label: { Label("Удалить", systemImage: "trash") }
                    }
                }
            }
            .searchable(text: $query, prompt: "Поиск по чатам")
            .navigationTitle("Чаты")
            .toolbar {
                Button { store.newChat() } label: { Image(systemName: "plus") }
            }
        }
    }
}

struct MemoryView: View {
    @EnvironmentObject var store: Store
    @State private var newFact = ""
    var body: some View {
        NavigationStack {
            List {
                Section("Память локальная, только явные факты") {
                    Toggle("Использовать память", isOn: $store.memoryEnabled)
                    HStack {
                        TextField("Новый факт", text: $newFact)
                        Button("Добавить") {
                            let t = newFact.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { store.memory.append(MemoryFact(text: t)); store.save(); newFact = "" }
                        }
                    }
                }
                Section("Факты (\(store.memory.count))") {
                    ForEach(store.memory) { f in
                        VStack(alignment: .leading) {
                            Text(f.text)
                            Text(f.date.formatted()).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { idx in store.memory.remove(atOffsets: idx); store.save() }
                }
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
            Form {
                Section("Модель (OpenAI-совместимый API)") {
                    TextField("Base URL", text: $store.baseURL)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Модель", text: $store.model)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("API-ключ (Keychain)", text: $store.apiKey)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Text(store.apiKey.isEmpty
                         ? "Ключа нет: работает локальный помощник, честно не LLM. Ключ в приложение не встроен."
                         : "Ключ сохранён в Keychain этого iPhone. Запросы уйдут на указанный Base URL.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Интерфейс") {
                    Picker("Тема", selection: $store.themeRaw) {
                        Text("Системная").tag("system")
                        Text("Светлая").tag("light")
                        Text("Тёмная").tag("dark")
                    }
                    Toggle("Озвучивать ответы", isOn: $store.speakAnswers)
                }
                Section("Статус") {
                    LabeledContent("Состояние", value: store.presence.title)
                    LabeledContent("Обработка", value: store.apiKey.isEmpty ? "на устройстве / локально" : "облако + устройство")
                    Text(OnDeviceAI.statusText).font(.caption).foregroundStyle(.secondary)
                    Text("Ядра: Apple Foundation Models (iOS 26+, если доступна), Vision OCR, Speech, облачная OpenAI-совместимая модель по ключу. Загрузка сторонней локальной LLM — опционально позже: честно покажем размер и память до загрузки, эвристику за LLM не выдаём.").font(.caption).foregroundStyle(.secondary)
                    LabeledContent("Чатов", value: "\(store.conversations.count)")
                    LabeledContent("Фактов памяти", value: "\(store.memory.count)")
                    if let t = store.lastTask {
                        LabeledContent("Последняя задача", value: "\(t.selectedMode) · \(t.executionLocation) · \(t.selectedModel)")
                    }
                }
                Section("Приватность") {
                    Text("Фото OCR и PDF читаются на устройстве. В облако уходит только текст запроса, история чата и текст вложения — и только если задан ключ и режим не OFFLINE.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Удалить все чаты и память", role: .destructive) { confirmClear = true }
                }
                Section("О приложении") {
                    Text("GosaGPT 1.0 · Presence System без фальшивых процентов · режимы AUTO…OFFLINE · честный локальный помощник вместо имитации LLM.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Настройки")
            .confirmationDialog("Удалить всё?", isPresented: $confirmClear) {
                Button("Удалить", role: .destructive) { store.clearAll() }
            }
        }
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
                .font(.title3)
                .foregroundStyle(rec.recording ? .red : .accentColor)
        }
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
