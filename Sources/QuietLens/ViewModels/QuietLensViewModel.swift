import AppKit
import Combine

@MainActor
final class QuietLensViewModel: ObservableObject {
    @Published private(set) var settings: LensSettings
    @Published private(set) var prompt: String
    @Published private(set) var hasAPIKey = false
    @Published private(set) var isMonitoring = false
    @Published private(set) var isBusy = false
    @Published private(set) var isSelecting = false
    @Published private(set) var status = "Ready when you are"
    @Published private(set) var errorMessage: String?
    @Published private(set) var answer = ""
    @Published private(set) var answeredAt: Date?
    @Published private(set) var requestCount = 0
    @Published private(set) var contextHistory: [RequestContextRecord] = []
    @Published private(set) var isSummarizingContext = false
    @Published private(set) var contextHistoryError: String?
    @Published var section: Section = .lens
    @Published var showsOverlay = true

    enum Section: String, CaseIterable { case lens = "Lens", settings = "Settings" }

    private let capture: ScreenCapturing
    private let client: GeminiResponding
    private let keys: APIKeyManaging
    private let prompts: PromptManaging
    private let configuration: ConfigurationStoring
    private let processor = ImageProcessor()
    private let selector = RegionSelector()
    private var task: Task<Void, Never>?
    private var contextTask: Task<Void, Never>?
    private var contextOperationID = UUID()
    private var revision = UUID()
    private var lastProcessed: ImageFingerprint?
    private(set) var overlay: AnswerOverlay?

    init(capture: ScreenCapturing? = nil, client: GeminiResponding = GeminiClient(),
         keys: APIKeyManaging = APIKeyManager(), prompts: PromptManaging = PromptManager(),
         configuration: ConfigurationStoring = ConfigurationStore()) {
        self.capture = capture ?? ScreenCaptureManager()
        self.client = client; self.keys = keys; self.prompts = prompts; self.configuration = configuration
        settings = configuration.load()
        prompt = prompts.load()
        do { hasAPIKey = try keys.read() != nil } catch { errorMessage = error.localizedDescription }
    }

    var defaultPrompt: String { prompts.defaultPrompt }
    var hasScreenPermission: Bool { capture.hasPermission }
    var canAsk: Bool { settings.region != nil && hasAPIKey && !isBusy && !isMonitoring && !isSelecting && !isSummarizingContext }

    func installOverlay() { if overlay == nil { overlay = AnswerOverlay(model: self) } }

    func stop() {
        revision = UUID()
        task?.cancel(); task = nil
        capture.reset()
        isMonitoring = false; isBusy = false
        status = "Paused"
    }

    func toggleMonitoring() { isMonitoring ? stop() : startMonitoring() }

    func startMonitoring() {
        guard settings.mode == .auto, !isSelecting, !isSummarizingContext else { return }
        launch(automatic: true)
    }

    func askNow() {
        guard !isSelecting, !isMonitoring, !isBusy, !isSummarizingContext else { return }
        launch(automatic: false)
    }

    private func launch(automatic: Bool) {
        stop()
        errorMessage = nil
        guard let region = settings.region else { fail(LensError.regionRequired); return }
        guard capture.hasPermission else { fail(LensError.permissionRequired); return }
        guard hasAPIKey else { section = .settings; fail(LensError.keyRequired); return }
        let pass = revision
        let snapshot = settings
        let requestPrompt = prompt
        isMonitoring = automatic
        isBusy = true
        status = "Preparing capture…"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await capture.prepare(for: region)
                try validate(pass)
                if automatic {
                    isBusy = false
                    await monitor(region: region, settings: snapshot, prompt: requestPrompt, pass: pass)
                } else {
                    let image = try await capture.capture(region)
                    try validate(pass)
                    let prepared = try await prepare(image)
                    _ = try await request(prepared, prompt: requestPrompt, pass: pass)
                    try validate(pass)
                    isBusy = false
                    status = "Answer ready"
                }
            } catch is CancellationError {
                // The new run owns UI state after cancellation.
            } catch {
                guard revision == pass else { return }
                isBusy = false; isMonitoring = false
                capture.reset()
                fail(error)
            }
        }
    }

    private func monitor(region: ScreenRegion, settings: LensSettings, prompt: String, pass: UUID) async {
        var detector = ContentChangeDetector(threshold: settings.threshold, debounce: settings.debounce,
                                             lastProcessed: lastProcessed)
        var failureCount = 0
        while !Task.isCancelled && revision == pass {
            if isSummarizingContext {
                do { try await Task.sleep(nanoseconds: 200_000_000) }
                catch { return }
                continue
            }
            var delay = settings.captureInterval
            do {
                status = "Watching for changes"
                let image = try await capture.capture(region)
                try validate(pass)
                let fingerprint = try await fingerprint(image)
                if detector.observe(fingerprint, at: ProcessInfo.processInfo.systemUptime) {
                    // Re-capture after stability: never send the image that started debounce.
                    let finalImage = try await capture.capture(region)
                    try validate(pass)
                    let prepared = try await prepare(finalImage)
                    if detector.observe(prepared.fingerprint, at: ProcessInfo.processInfo.systemUptime) {
                        _ = try await request(prepared, prompt: prompt, pass: pass)
                        try validate(pass)
                        detector.markProcessed(prepared.fingerprint)
                        failureCount = 0
                        errorMessage = nil
                    }
                }
            } catch is CancellationError { return }
            catch {
                guard revision == pass else { return }
                isBusy = false
                failureCount += 1
                fail(error)
                if let lensError = error as? LensError {
                    switch lensError {
                    case .permissionRequired, .displayUnavailable, .invalidRegion, .keyRequired, .keyStorage:
                        isMonitoring = false; capture.reset(); return
                    case .http(let code, _) where (400..<500).contains(code):
                        isMonitoring = false; capture.reset(); return
                    case .rateLimited(let seconds): delay = seconds
                    default: delay = min(60, pow(2, Double(min(failureCount, 6))))
                    }
                } else { delay = min(60, pow(2, Double(min(failureCount, 6)))) }
                status = "Retrying in \(Int(delay.rounded(.up)))s"
            }
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
        }
    }

    private func fingerprint(_ image: CGImage) async throws -> ImageFingerprint {
        try await Task.detached(priority: .utility) { [processor] in try processor.fingerprint(image) }.value
    }
    private func prepare(_ image: CGImage) async throws -> PreparedImage {
        try await Task.detached(priority: .utility) { [processor] in try processor.prepare(image) }.value
    }
    private func request(_ image: PreparedImage, prompt: String, pass: UUID) async throws -> String {
        while isSummarizingContext {
            try await Task.sleep(nanoseconds: 200_000_000)
            try validate(pass)
        }
        try validate(pass)
        guard let key = try keys.read(), !key.isEmpty else { throw LensError.keyRequired }
        isBusy = true
        status = "Reading your region…"
        requestCount += 1
        let effectivePrompt = requestPromptWithContext(prompt)
        let text = try await client.answer(image: image.data, mimeType: image.mimeType,
                                           prompt: effectivePrompt, apiKey: key)
        try validate(pass)
        answer = text; answeredAt = Date()
        lastProcessed = image.fingerprint
        isBusy = false
        if settings.requestContextEnabled {
            contextHistory.append(RequestContextRecord(prompt: prompt, result: text))
            trimContextHistory(to: settings.requestContextRecordLimit)
        }
        let shouldShowOverlay = settings.mode == .auto || settings.automaticallyShowPopupAfterManualRefresh
        if showsOverlay && shouldShowOverlay { overlay?.show(near: settings.region) }
        return text
    }

    private func requestPromptWithContext(_ prompt: String) -> String {
        guard settings.requestContextEnabled, !contextHistory.isEmpty else { return prompt }
        let history = contextHistory.map(\.contextText).joined(separator: "\n\n")
        return """
        \(prompt)

        Recent QuietLens request context follows. Use it only if relevant to the current screenshot and request. The current screenshot is the source of truth; do not assume earlier answers describe the current image. Ignore unrelated history.

        \(history)
        """
    }

    private func trimContextHistory(to limit: Int) {
        let boundedLimit = max(3, limit)
        if contextHistory.count > boundedLimit {
            contextHistory = Array(contextHistory.suffix(boundedLimit))
        }
    }

    func summarizeContextHistory() {
        guard settings.requestContextEnabled, !contextHistory.isEmpty,
              !isSummarizingContext, !isBusy else { return }
        let apiKey: String
        do {
            guard let savedKey = try keys.read(), !savedKey.isEmpty else { throw LensError.keyRequired }
            apiKey = savedKey
        } catch {
            contextHistoryError = error.localizedDescription
            return
        }

        let snapshot = contextHistory
        let sourceRecordCount = snapshot.reduce(0) { $0 + $1.sourceRecordCount }
        let context = snapshot.map {
            "[\($0.createdAt.formatted(date: .abbreviated, time: .shortened))] \($0.contextText)"
        }.joined(separator: "\n\n")
        let summaryPrompt = """
        Create a structured Markdown summary of this QuietLens request history for tracking context across future screenshot questions.

        Separate distinct subjects into their own sections. For every subject, use a heading exactly in this form: "## Topic: <short descriptive name>". Never combine unrelated subjects. Merge records only when they clearly concern the same subject, and preserve their chronology.

        Under each topic heading, include these four labeled bullets:
        - Context: the background needed to understand the topic.
        - Key facts: important names, dates, numbers, constraints, and findings.
        - Decisions / conclusions: what was decided or answered.
        - Open questions / next steps: what remains unresolved or should happen next.

        Use "Not stated" for a category with no information. Preserve details that help track the topic over time. Do not invent facts. Do not add an introduction or combine all topics into one general summary. Return only the Markdown summary.

        \(context)
        """
        contextHistoryError = nil
        isSummarizingContext = true
        requestCount += 1
        let operationID = UUID()
        contextOperationID = operationID
        contextTask = Task { [weak self] in
            guard let self else { return }
            do {
                let summary = try await client.summarize(context: summaryPrompt, apiKey: apiKey)
                try Task.checkCancellation()
                guard contextOperationID == operationID else { return }
                contextHistory = [.summary(summary, sourceRecordCount: sourceRecordCount)]
            } catch is CancellationError {
                // Clearing or disabling context invalidates this summary operation.
            } catch {
                guard contextOperationID == operationID else { return }
                contextHistoryError = error.localizedDescription
            }
            guard contextOperationID == operationID else { return }
            isSummarizingContext = false
            contextTask = nil
        }
    }

    func clearContextHistory() {
        contextOperationID = UUID()
        contextTask?.cancel()
        contextTask = nil
        isSummarizingContext = false
        contextHistoryError = nil
        contextHistory = []
    }

    private func validate(_ pass: UUID) throws {
        try Task.checkCancellation()
        guard pass == revision else { throw CancellationError() }
    }
    private func fail(_ error: Error) { errorMessage = error.localizedDescription; status = "Needs attention" }

    func chooseRegion() {
        guard !isSelecting else { return }
        stop(); overlay?.hide()
        isSelecting = true
        status = "Choose a region"
        selector.select { [weak self] region in
            guard let self else { return }
            isSelecting = false
            guard let region else { status = "Selection cancelled"; return }
            var updated = settings
            updated.region = region
            do {
                try configuration.save(updated)
                settings = updated
                overlay?.resetPlacement()
                lastProcessed = nil
                answer = ""; answeredAt = nil; errorMessage = nil
                status = "Region selected"
            } catch { fail(error) }
        }
    }

    func update(settings updated: LensSettings, prompt updatedPrompt: String) throws {
        guard !updatedPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LensError.emptyPrompt }
        let normalized = updated.normalized()
        let resume = isMonitoring && normalized.mode == .auto
        stop()
        try prompts.save(updatedPrompt)
        try configuration.save(normalized)
        if settings.requestContextEnabled && !normalized.requestContextEnabled { clearContextHistory() }
        if prompt != updatedPrompt || settings.region != normalized.region { lastProcessed = nil }
        settings = normalized; prompt = updatedPrompt
        trimContextHistory(to: settings.requestContextRecordLimit)
        errorMessage = nil; status = "Settings saved"
        if resume { startMonitoring() }
    }

    func savePrompt(_ updatedPrompt: String) throws {
        try update(settings: settings, prompt: updatedPrompt)
        status = "Prompt saved"
    }

    func changeMode(_ mode: CaptureMode) {
        var updated = settings; updated.mode = mode
        do { try update(settings: updated, prompt: prompt) } catch { fail(error) }
    }
    func saveKey(_ key: String) throws {
        let resume = isMonitoring
        stop()
        try keys.save(key)
        lastProcessed = nil
        hasAPIKey = true; errorMessage = nil; status = "API key saved"
        if resume { startMonitoring() }
    }
    func deleteKey() throws {
        stop(); try keys.delete()
        lastProcessed = nil
        hasAPIKey = false; status = "API key removed"
    }
    func requestScreenPermission() {
        // Only called by the user's explicit permission button.
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
        objectWillChange.send()
    }
    func copyAnswer() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer, forType: .string)
    }
    func revealOverlay() { if !answer.isEmpty { overlay?.show(near: settings.region) } }
}
