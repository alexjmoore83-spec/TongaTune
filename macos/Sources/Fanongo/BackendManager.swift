import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class BackendManager: ObservableObject {
    @Published var stations: [RadioStation] = []
    @Published var selectedStationId: String = "radio-tonga-1"
    @Published var activeStationId: String?
    @Published var status: String = "starting"
    @Published var statusDetail: String = "Initializing local ML engine..."
    @Published var nowPlaying: String = ""
    @Published var backendReady: Bool = false
    @Published var audioConnected: Bool = false

    @Published var captions: [CaptionEntry] = []
    @Published var audioLevel: Double = 0.0
    @Published var audioPeak: Double = 0.0
    @Published var rssMb: Double = 0.0

    @Published var settings = PipelineSettings()
    @Published var volume: Float = 0.85 {
        didSet { pcmPlayer.volume = volume }
    }
    @Published var isMuted: Bool = false {
        didSet { pcmPlayer.isMuted = isMuted }
    }

    @Published var benchmarkRunning: Bool = false
    @Published var benchmarkResult: BenchmarkResponse?
    @Published var lastError: String?
    @Published var autoSaveEnglish: Bool = UserDefaults.standard.object(forKey: "fanongo.autoSaveEnglish") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoSaveEnglish, forKey: "fanongo.autoSaveEnglish") }
    }
    @Published var lastSavedURL: URL?
    @Published var savedBanner: Bool = false
    @Published var geminiConfiguredOnBackend: Bool = false
    @Published var fallbackNotice: String?
    @Published var geminiApiKey: String = UserDefaults.standard.string(forKey: "fanongo.geminiApiKey") ?? "" {
        didSet {
            UserDefaults.standard.set(geminiApiKey, forKey: "fanongo.geminiApiKey")
            pushSettings()
        }
    }

    private let baseURL = URL(string: "http://127.0.0.1:8765")!
    private var backendProcess: Process?
    private var ownedBackend = false
    private var wsTask: URLSessionWebSocketTask?
    private let pcmPlayer = PCMAudioPlayer()
    private var audioStartedForCurrentStream = false

    init() {
        settings.geminiAutoRotate = UserDefaults.standard.bool(forKey: "fanongo.geminiAutoRotate")
        if !geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.pipelineMode = "gemini_audio"
            settings.chunkSeconds = 12.0
        }
        pcmPlayer.onStatusChange = { [weak self] connected, errMsg in
            Task { @MainActor [weak self] in
                self?.audioConnected = connected
                if let errMsg, !errMsg.isEmpty {
                    self?.lastError = errMsg
                }
            }
        }
    }

    var selectedStation: RadioStation? {
        stations.first { $0.id == selectedStationId }
    }

    var activeStation: RadioStation? {
        guard let activeStationId else { return nil }
        return stations.first { $0.id == activeStationId }
    }

    var isStreaming: Bool {
        activeStationId != nil && status != "idle" && status != "starting"
    }

    var avgAsrMs: Double {
        guard !captions.isEmpty else { return 0 }
        return captions.map(\.asrMs).reduce(0, +) / Double(captions.count)
    }

    var avgMtMs: Double {
        guard !captions.isEmpty else { return 0 }
        return captions.map(\.mtMs).reduce(0, +) / Double(captions.count)
    }

    var avgRtf: Double {
        guard !captions.isEmpty else { return 0 }
        return captions.map(\.rtf).reduce(0, +) / Double(captions.count)
    }

    func bootstrap() {
        Task {
            let alreadyUp = await checkHealthOnce()
            if !alreadyUp {
                launchBackendSubprocess()
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if await checkHealthOnce() {
                        break
                    }
                }
            }
            await fetchStations()
            connectWebSocket()
        }
    }

    func shutdown() {
        pcmPlayer.stop()
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        if ownedBackend, let proc = backendProcess, proc.isRunning {
            proc.terminate()
            let deadline = Date().addingTimeInterval(2.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        backendProcess = nil
    }

    private func resolveProjectRoot() -> URL {
        if let envPath = ProcessInfo.processInfo.environment["FANONGO_ROOT"] {
            return URL(fileURLWithPath: envPath)
        }
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: bundleParent.appendingPathComponent("backend/server.py").path) {
            return bundleParent
        }
        return URL(fileURLWithPath: "/Users/alexmoore/fanongo")
    }

    private func launchBackendSubprocess() {
        let fm = FileManager.default
        let resURL = Bundle.main.resourceURL
        let bundledPython = resURL?.appendingPathComponent("runtime/bin/python3")
        let bundledBackend = resURL?.appendingPathComponent("backend/server.py")

        let pythonPath: String
        let workDir: URL
        let pythonRoot: String
        let hfHome: String
        let cachePy: String
        let logDir: URL

        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"

        if let bp = bundledPython, let bb = bundledBackend,
           fm.isExecutableFile(atPath: bp.path), fm.fileExists(atPath: bb.path),
           let res = resURL {
            pythonPath = bp.path
            workDir = res
            pythonRoot = res.path
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            let ttSupport = appSupport.appendingPathComponent("TongaTune", isDirectory: true)
            try? fm.createDirectory(at: ttSupport, withIntermediateDirectories: true)
            hfHome = ttSupport.appendingPathComponent("hf-cache").path
            cachePy = ttSupport.appendingPathComponent("py-cache").path

            let logsRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/TongaTune", isDirectory: true)
            try? fm.createDirectory(at: logsRoot, withIntermediateDirectories: true)
            logDir = logsRoot

            let bundledBin = res.appendingPathComponent("bin").path
            let runtimeBin = res.appendingPathComponent("runtime/bin").path
            env["PATH"] = "\(bundledBin):\(runtimeBin):/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
            let bundledFFmpeg = res.appendingPathComponent("bin/ffmpeg")
            if fm.isExecutableFile(atPath: bundledFFmpeg.path) {
                env["TONGATUNE_FFMPEG"] = bundledFFmpeg.path
            }
            let bundledModels = res.appendingPathComponent("models")
            if fm.fileExists(atPath: bundledModels.path) {
                env["TONGATUNE_MODELS_DIR"] = bundledModels.path
            }
            let bundledSamples = res.appendingPathComponent("samples")
            if fm.fileExists(atPath: bundledSamples.path) {
                env["TONGATUNE_SAMPLES_DIR"] = bundledSamples.path
            }
        } else {
            let root = resolveProjectRoot()
            pythonPath = root.appendingPathComponent(".venv-ml/bin/python").path
            guard fm.isExecutableFile(atPath: pythonPath) else {
                status = "error"
                statusDetail = "Python ML environment not found at \(pythonPath)"
                return
            }
            workDir = root
            pythonRoot = root.path
            hfHome = root.appendingPathComponent(".cache-hf").path
            cachePy = root.appendingPathComponent(".cache-py").path
            logDir = root
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = ["-m", "backend.server", "--host", "127.0.0.1", "--port", "8765"]
        proc.currentDirectoryURL = workDir

        env["PYTHONPATH"] = pythonRoot
        env["PYTHONNOUSERSITE"] = "1"
        env["HF_HOME"] = hfHome
        env["TONGATUNE_CACHE_PY"] = cachePy
        proc.environment = env

        let logURL = logDir.appendingPathComponent("backend_server.log")
        fm.createFile(atPath: logURL.path, contents: nil)
        if let fh = try? FileHandle(forWritingTo: logURL) {
            proc.standardOutput = fh
            proc.standardError = fh
        }

        do {
            try proc.run()
            backendProcess = proc
            ownedBackend = true
            status = "starting"
            statusDetail = "Launching TongaTune neural engine..."
        } catch {
            status = "error"
            statusDetail = "Failed to launch backend: \(error.localizedDescription)"
        }
    }

    private func checkHealthOnce() async -> Bool {
        let url = baseURL.appendingPathComponent("api/health")
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
            let health = try JSONDecoder().decode(HealthResponse.self, from: data)
            backendReady = health.ok
            if let rss = health.rssMb { rssMb = rss }
            if let gc = health.geminiConfigured { geminiConfiguredOnBackend = gc }
            if status == "starting" {
                status = health.status
                statusDetail = health.status == "idle" ? "Ready" : health.status
            }
            return true
        } catch {
            return false
        }
    }

    func fetchStations() async {
        let url = baseURL.appendingPathComponent("api/stations")
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoded = try JSONDecoder().decode(StationsResponse.self, from: data)
            stations = decoded.stations
            backendReady = true
            if status == "starting" {
                status = "idle"
                statusDetail = "Standby — select a Tonga frequency"
            }
        } catch {
            lastError = "Could not load stations: \(error.localizedDescription)"
        }
    }

    func startStream(stationId: String? = nil) {
        let targetId = stationId ?? selectedStationId
        selectedStationId = targetId
        activeStationId = targetId
        audioStartedForCurrentStream = false
        pcmPlayer.stop()
        lastError = nil

        Task {
            do {
                let url = baseURL.appendingPathComponent("api/stream/start")
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let body: [String: Any] = [
                    "station_id": targetId,
                    "pipeline_mode": settings.pipelineMode,
                    "gemini_model": settings.geminiModel,
                    "gemini_auto_rotate": settings.geminiAutoRotate,
                    "gemini_api_key": geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                    "asr_model": settings.asrModel,
                    "asr_lang": settings.asrLang,
                    "mt_model": settings.mtModel,
                    "chunk_seconds": settings.chunkSeconds,
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (_, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                    lastError = "Stream start failed (HTTP \(http.statusCode))"
                }
            } catch {
                lastError = "Failed to start stream: \(error.localizedDescription)"
            }
        }
    }

    func stopStream() {
        pcmPlayer.stop()
        audioStartedForCurrentStream = false
        audioConnected = false
        activeStationId = nil
        audioLevel = 0
        audioPeak = 0

        Task {
            let url = baseURL.appendingPathComponent("api/stream/stop")
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    func pushSettings() {
        UserDefaults.standard.set(settings.geminiAutoRotate, forKey: "fanongo.geminiAutoRotate")
        Task {
            let url = baseURL.appendingPathComponent("api/settings")
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "pipeline_mode": settings.pipelineMode,
                "gemini_model": settings.geminiModel,
                "gemini_auto_rotate": settings.geminiAutoRotate,
                "gemini_api_key": geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                "asr_model": settings.asrModel,
                "asr_lang": settings.asrLang,
                "mt_model": settings.mtModel,
                "chunk_seconds": settings.chunkSeconds,
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let gc = obj["gemini_configured"] as? Bool {
                geminiConfiguredOnBackend = gc
            }
        }
    }

    func runBenchmark() {
        guard !benchmarkRunning else { return }
        benchmarkRunning = true
        lastError = nil

        Task {
            defer { benchmarkRunning = false }
            do {
                let url = baseURL.appendingPathComponent("api/benchmark")
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 240
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let body: [String: Any] = [
                    "pipeline_mode": settings.pipelineMode,
                    "gemini_model": settings.geminiModel,
                    "gemini_auto_rotate": settings.geminiAutoRotate,
                    "gemini_api_key": geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                    "asr_model": settings.asrModel,
                    "asr_lang": settings.asrLang,
                    "mt_model": settings.mtModel,
                ]
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, _) = try await URLSession.shared.data(for: req)
                let decoded = try JSONDecoder().decode(BenchmarkResponse.self, from: data)
                benchmarkResult = decoded
                rssMb = decoded.rssMb
            } catch {
                lastError = "Benchmark failed: \(error.localizedDescription)"
            }
        }
    }

    func clearCaptions() {
        captions.removeAll()
    }

    func formattedTranscript() -> String {
        captions.reversed().map { item in
            "[\(item.timestamp)] (\(item.stationName))\nTO: \(item.tonganText)\nEN: \(item.englishText)\n"
        }.joined(separator: "\n")
    }

    func formattedEnglishTranscript() -> String {
        captions.reversed().map { item in
            "[\(formatShortTime(item.timestamp))] [\(item.stationName)]\n\(item.englishText)\n"
        }.joined(separator: "\n")
    }

    var transcriptsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        return docs.appendingPathComponent("Fanongo", isDirectory: true)
    }

    var currentAutoSaveURL: URL {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let day = df.string(from: Date())
        return transcriptsDirectory.appendingPathComponent("fanongo-english-\(day).txt")
    }

    func saveEnglishTranscriptWithPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.directoryURL = transcriptsDirectory
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd-HHmm"
        panel.nameFieldStringValue = "fanongo-english-\(df.string(from: Date())).txt"
        panel.title = "Save English Transcript"
        panel.message = "Choose where to save the English radio transcript (.txt)"

        try? FileManager.default.createDirectory(at: transcriptsDirectory, withIntermediateDirectories: true)

        if panel.runModal() == .OK, let url = panel.url {
            let content = formattedEnglishTranscript()
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                lastSavedURL = url
                savedBanner = true
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    savedBanner = false
                }
            } catch {
                lastError = "Failed to save transcript: \(error.localizedDescription)"
            }
        }
    }

    func revealSavedTranscriptsFolder() {
        try? FileManager.default.createDirectory(at: transcriptsDirectory, withIntermediateDirectories: true)
        if let url = lastSavedURL, FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if FileManager.default.fileExists(atPath: currentAutoSaveURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([currentAutoSaveURL])
        } else {
            NSWorkspace.shared.open(transcriptsDirectory)
        }
    }

    private func appendEnglishCaptionToAutoSave(_ entry: CaptionEntry) {
        guard autoSaveEnglish else { return }
        let trimmed = entry.englishText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let dir = transcriptsDirectory
        let fileURL = currentAutoSaveURL
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let line = "[\(formatShortTime(entry.timestamp))] [\(entry.stationName)] \(trimmed)\n"
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                try handle.seekToEnd()
                if let data = line.data(using: .utf8) {
                    try handle.write(contentsOf: data)
                }
                try handle.close()
            } else {
                let header = "# Fanongo English Radio Transcripts\n\n"
                try (header + line).write(to: fileURL, atomically: true, encoding: .utf8)
            }
            lastSavedURL = fileURL
        } catch {
            lastError = "Auto-save error: \(error.localizedDescription)"
        }
    }

    private func formatShortTime(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return iso }
        let out = DateFormatter()
        out.dateFormat = "HH:mm:ss"
        return out.string(from: date)
    }

    private func startAudioPlayerIfNeeded() {
        guard !audioStartedForCurrentStream else { return }
        audioStartedForCurrentStream = true
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let pcmURL = URL(string: "http://127.0.0.1:8765/api/stream/pcm?t=\(ts)")!
        pcmPlayer.volume = volume
        pcmPlayer.isMuted = isMuted
        pcmPlayer.start(url: pcmURL)
    }

    private func connectWebSocket() {
        wsTask?.cancel()
        let wsURL = URL(string: "ws://127.0.0.1:8765/ws")!
        let task = URLSession.shared.webSocketTask(with: wsURL)
        wsTask = task
        task.resume()
        receiveNextMessage(on: task)
    }

    private func receiveNextMessage(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message {
                        self.handleWSJSON(text)
                    }
                    self.receiveNextMessage(on: task)
                case .failure:
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if self.wsTask === task {
                        self.connectWebSocket()
                    }
                }
            }
        }
    }

    private func handleWSJSON(_ text: String) {
        guard let data = text.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = dict["type"] as? String
        else { return }

        switch type {
        case "snapshot", "status":
            if let st = dict["status"] as? String {
                status = st
                if st == "live" {
                    startAudioPlayerIfNeeded()
                } else if st == "idle" {
                    pcmPlayer.stop()
                    audioStartedForCurrentStream = false
                    audioConnected = false
                    activeStationId = nil
                }
            }
            if let detail = dict["detail"] as? String, !detail.isEmpty {
                statusDetail = detail
            }
            if let sid = dict["station_id"] as? String {
                activeStationId = sid
            }
            if let np = dict["now_playing"] as? String, !np.isEmpty {
                nowPlaying = np
            }
            if let rss = dict["rss_mb"] as? Double {
                rssMb = rss
            }
        case "level":
            if let rms = dict["rms"] as? Double { audioLevel = rms }
            if let peak = dict["peak"] as? Double { audioPeak = peak }
        case "metadata":
            if let np = dict["now_playing"] as? String {
                nowPlaying = np
            }
        case "caption":
            if let entry = try? JSONDecoder().decode(CaptionEntry.self, from: data) {
                captions.insert(entry, at: 0)
                if captions.count > 200 {
                    captions.removeLast(captions.count - 200)
                }
                fallbackNotice = entry.fallbackReason
                appendEnglishCaptionToAutoSave(entry)
                if let rss = dict["rss_mb"] as? Double {
                    rssMb = rss
                }
            }
        case "error":
            if let msg = dict["message"] as? String {
                lastError = msg
            }
        default:
            break
        }
    }
}
