import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var backend: BackendManager
    @Binding var themeRaw: String

    @Environment(\.colorScheme) private var scheme
    @State private var searchText = ""
    @State private var showInspector = true
    @State private var copiedBanner = false
    @State private var showRawASR = false
    @State private var showGeminiKey = false

    private var appleChipName: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "Apple Silicon" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        let raw = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Apple Silicon" : raw
    }

    private var palette: SciFiPalette {
        SciFiPalette(isDark: scheme == .dark)
    }

    private var filteredCaster: [RadioStation] {
        filterStations(backend.stations.filter { $0.source == "caster" })
    }

    private var filteredZeno: [RadioStation] {
        filterStations(backend.stations.filter { $0.source == "zeno" })
    }

    private func filterStations(_ list: [RadioStation]) -> [RadioStation] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter {
            $0.name.lowercased().contains(q)
            || $0.subtitle.lowercased().contains(q)
            || $0.genre.lowercased().contains(q)
            || $0.frequency.lowercased().contains(q)
        }
    }

    var body: some View {
        ZStack {
            NeonGlassBackdrop()

            HStack(spacing: 14) {
                stationSidebar
                    .frame(width: 286)

                mainStage
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)

                if showInspector {
                    inspectorPanel
                        .frame(width: 336)
                }
            }
            .padding(14)
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                statusPill

                Picker("Theme", selection: $themeRaw) {
                    ForEach(UIThemeMode.allCases) { mode in
                        Label(mode.label, systemImage: mode.icon).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .help("Switch Cyber Dark / Cryo Light / Auto theme")

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        showInspector.toggle()
                    }
                } label: {
                    Image(systemName: showInspector ? "sidebar.right" : "cpu")
                        .foregroundStyle(palette.neonCyan)
                }
                .help("Toggle Neural Pipeline & Benchmark HUD")
            }
        }
    }

    // MARK: - Sidebar

    private var stationSidebar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if let iconPath = Bundle.main.path(forResource: "AppIcon_1024", ofType: "png"),
                   let nsImg = NSImage(contentsOfFile: iconPath) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .shadow(color: palette.neonCyan.opacity(0.4), radius: 6)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(palette.accentGradient)
                            .frame(width: 36, height: 36)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("TongaTune")
                            .font(.system(size: 17, weight: .black, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        palette.neonCyan,
                                        Color(red: 0.38, green: 0.56, blue: 1.0),
                                        palette.neonMagenta,
                                        palette.neonEmerald,
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .shadow(color: palette.neonCyan.opacity(palette.isDark ? 0.45 : 0.2), radius: 6)
                        TongaFlagView(width: 20, height: 12.5)
                    }
                    Text("TONGA SIGNAL ARRAY")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.neonCyan)
                        .tracking(1.4)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.neonCyan)
                    .font(.caption)
                TextField("Scan Tonga frequencies...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(palette.isDark ? 0.08 : 0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.neonCyan.opacity(0.28), lineWidth: 0.8)
            )
            .padding(.horizontal, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if !filteredCaster.isEmpty {
                        sectionHeader("TBC OFFICIAL · CASTER.FM")
                        ForEach(filteredCaster) { station in
                            stationRow(station)
                        }
                    }

                    if !filteredZeno.isEmpty {
                        sectionHeader("ZENO.FM TONGA RELAY (\(filteredZeno.count))")
                            .padding(.top, 6)
                        ForEach(filteredZeno) { station in
                            stationRow(station)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }

            TongaMapView(
                isStreaming: backend.isStreaming,
                activeStationName: backend.activeStation?.name,
                palette: palette
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .neonGlassCard(cornerRadius: 18)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .tracking(1.2)
            .foregroundStyle(palette.neonCyan.opacity(0.85))
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    private func stationRow(_ station: RadioStation) -> some View {
        let isSelected = backend.selectedStationId == station.id
        let isActive = backend.activeStationId == station.id && backend.isStreaming

        return Button {
            backend.selectedStationId = station.id
            if backend.isStreaming && backend.activeStationId != station.id {
                backend.startStream(stationId: station.id)
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill((isActive ? palette.neonMagenta : palette.neonCyan).opacity(0.18))
                        .frame(width: 32, height: 32)
                    Image(systemName: isActive ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isActive ? palette.neonMagenta : palette.neonCyan)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(station.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(station.frequency)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(palette.neonCyan.opacity(0.14))
                            .foregroundStyle(palette.neonCyan)
                            .clipShape(Capsule())
                        Text(station.genre)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)

                if isActive {
                    Circle()
                        .fill(palette.neonEmerald)
                        .frame(width: 7, height: 7)
                        .shadow(color: palette.neonEmerald, radius: 5)
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? palette.neonCyan.opacity(palette.isDark ? 0.16 : 0.12) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? palette.neonCyan.opacity(0.55) : Color.primary.opacity(0.05),
                        lineWidth: isSelected ? 1.1 : 0.6
                    )
            )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                backend.startStream(stationId: station.id)
            }
        )
    }

    // MARK: - Main Stage

    private var mainStage: some View {
        VStack(spacing: 14) {
            playerHeader
                .padding(16)
                .neonGlassCard(cornerRadius: 18, highlight: backend.isStreaming)

            if let err = backend.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(err)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") { backend.lastError = nil }
                        .buttonStyle(.borderless)
                        .font(.caption.bold())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .neonGlassCard(cornerRadius: 12)
            }

            liveCaptionBanner
                .padding(18)
                .neonGlassCard(cornerRadius: 18, highlight: true)

            captionHistoryList
                .neonGlassCard(cornerRadius: 18)
        }
    }

    private var playerHeader: some View {
        let station = backend.activeStation ?? backend.selectedStation
        let isPlayingSelected = backend.isStreaming && backend.activeStationId == backend.selectedStationId

        return HStack(alignment: .center, spacing: 14) {
            Button {
                if isPlayingSelected {
                    backend.stopStream()
                } else {
                    backend.startStream(stationId: backend.selectedStationId)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            isPlayingSelected
                            ? LinearGradient(colors: [palette.neonMagenta, Color.red], startPoint: .topLeading, endPoint: .bottomTrailing)
                            : palette.accentGradient
                        )
                        .frame(width: 48, height: 48)
                        .shadow(color: (isPlayingSelected ? palette.neonMagenta : palette.neonCyan).opacity(0.45), radius: 10)
                    Image(systemName: isPlayingSelected ? "stop.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .disabled(!backend.backendReady)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(station?.name ?? "Select a station")
                        .font(.system(size: 16.5, weight: .bold))
                        .lineLimit(1)
                        .layoutPriority(1)

                    if let src = station?.source {
                        Text(src == "caster" ? "CASTER" : "ZENO")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((src == "caster" ? palette.neonMagenta : palette.neonCyan).opacity(0.18))
                            .foregroundStyle(src == "caster" ? palette.neonMagenta : palette.neonCyan)
                            .clipShape(Capsule())
                    }

                    if backend.audioConnected {
                        Text("44.1kHz PCM")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.neonEmerald.opacity(0.18))
                            .foregroundStyle(palette.neonEmerald)
                            .clipShape(Capsule())
                    }
                }

                Text(backend.nowPlaying.isEmpty ? (station?.subtitle ?? backend.statusDetail) : backend.nowPlaying)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HolographicSpectrumView(level: backend.audioLevel, peak: backend.audioPeak, palette: palette)
                .frame(width: 96, height: 30)

            HStack(spacing: 8) {
                Button {
                    backend.isMuted.toggle()
                } label: {
                    Image(systemName: backend.isMuted || backend.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(backend.isMuted ? palette.neonMagenta : palette.neonCyan)
                }
                .buttonStyle(.plain)

                Slider(value: $backend.volume, in: 0...1)
                    .tint(palette.neonCyan)
                    .frame(width: 88)
            }
        }
    }

    private var liveCaptionBanner: some View {
        let latest = backend.captions.first
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("NEURAL TONGAN → ENGLISH HUD", systemImage: "sparkles")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(palette.neonCyan)

                Spacer()

                if let latest {
                    let normStr = (latest.normMs ?? 0) > 0 ? " · NORM \(Int(latest.normMs ?? 0))ms" : ""
                    Text("ASR \(Int(latest.asrMs))ms\(normStr) · MT \(Int(latest.mtMs))ms · \(String(format: "%.2fx", latest.rtf))")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if let latest {
                Text(latest.englishText)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 4) {
                    Text("LEA FAKA-TONGA")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.neonMagenta)
                    Text(latest.tonganText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(backend.isStreaming
                     ? "Signal locked on \(backend.activeStation?.name ?? "stream") — decoding live Tongan speech..."
                     : "Select a station and press Play to stream live audio with Tongan-to-English neural captions.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var captionHistoryList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("LOG (\(backend.captions.count))")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(palette.neonCyan)
                    .fixedSize()

                Spacer(minLength: 4)

                Toggle("Auto .txt", isOn: $backend.autoSaveEnglish)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .fixedSize()
                    .help("Automatically append English transcripts to ~/Documents/Fanongo/")

                Toggle("Raw", isOn: $showRawASR)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .fixedSize()

                if backend.savedBanner {
                    Text("Saved!")
                        .font(.caption.bold())
                        .foregroundStyle(palette.neonEmerald)
                } else if copiedBanner {
                    Text("Copied!")
                        .font(.caption.bold())
                        .foregroundStyle(palette.neonEmerald)
                }

                Button {
                    backend.saveEnglishTranscriptWithPanel()
                } label: {
                    Label("Save .txt", systemImage: "square.and.arrow.down")
                }
                .controlSize(.small)
                .disabled(backend.captions.isEmpty)
                .help("Save English transcripts to a .txt file")

                Button {
                    backend.revealSavedTranscriptsFolder()
                } label: {
                    Image(systemName: "folder")
                }
                .controlSize(.small)
                .help("Reveal saved English transcripts folder in Finder")

                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(backend.formattedEnglishTranscript(), forType: .string)
                    copiedBanner = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedBanner = false
                    }
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
                .disabled(backend.captions.isEmpty)
                .help("Copy English transcripts to clipboard")

                Button("Clear") {
                    backend.clearCaptions()
                }
                .controlSize(.small)
                .disabled(backend.captions.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.3)

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(backend.captions) { item in
                        captionRow(item)
                    }
                }
                .padding(14)
            }
        }
    }

    private func captionRow(_ item: CaptionEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.stationName)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.neonCyan)
                Text("· \(String(format: "%.1fs", item.durationS))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(item.asrModel)/\(item.asrLang) → \(item.mtModel) · \(String(format: "%.2fx", item.rtf))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Text(item.englishText)
                .font(.system(size: 14, weight: .semibold))
                .textSelection(.enabled)

            Text(item.tonganText)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            if showRawASR, let raw = item.rawAsrText, raw != item.tonganText {
                Text("Raw ASR: \(raw)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(palette.isDark ? 0.05 : 0.035))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.neonCyan.opacity(0.18), lineWidth: 0.7)
        )
    }

    // MARK: - Inspector

    private var inspectorPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("NEURAL CORE")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(palette.neonCyan)

                inspectorCard("TRANSLATION PIPELINE") {
                    Picker("Mode", selection: $backend.settings.pipelineMode) {
                        Text("Gemini Flash Audio").tag("gemini_audio")
                        Text("Whisper + Gemini Text").tag("gemini_text")
                        Text("Whisper + Gemma 4 + MADLAD").tag("tongan_smart")
                        Text("Gemma 4 Audio + MADLAD").tag("gemma4_audio")
                        Text("Whisper + MADLAD (Fast)").tag("fast")
                    }
                    .onChange(of: backend.settings.pipelineMode) { _, newMode in
                        if newMode == "gemini_audio" && backend.settings.chunkSeconds < 10.0 {
                            backend.settings.chunkSeconds = 12.0
                        }
                        backend.pushSettings()
                    }

                    if backend.settings.pipelineMode == "gemini_audio" || backend.settings.pipelineMode == "gemini_text" {
                        Picker("Gemini", selection: $backend.settings.geminiModel) {
                            Text("3.5 Flash-Lite (Free)").tag("gemini-3.5-flash-lite")
                            Text("3.8 Flash (Free)").tag("gemini-3.8-flash")
                            Text("Hydrogen (Free)").tag("gemini-4-hydrogen")
                        }
                        .onChange(of: backend.settings.geminiModel) { _, _ in backend.pushSettings() }
                    }

                    if backend.settings.pipelineMode != "gemini_audio" {
                        Picker("ASR Model", selection: $backend.settings.asrModel) {
                            Text("Large v3 (~3 GB)").tag("large-v3")
                            Text("Large v3 Turbo (~1.5 GB)").tag("turbo")
                        }
                        .disabled(backend.settings.pipelineMode == "gemma4_audio")
                        .onChange(of: backend.settings.asrModel) { _, _ in backend.pushSettings() }

                        Picker("Prompt Lang", selection: $backend.settings.asrLang) {
                            Text("Māori (mi)").tag("mi")
                            Text("Hawaiian (haw)").tag("haw")
                        }
                        .disabled(backend.settings.pipelineMode == "gemma4_audio")
                        .onChange(of: backend.settings.asrLang) { _, _ in backend.pushSettings() }
                    }

                    if backend.settings.pipelineMode != "gemini_audio" && backend.settings.pipelineMode != "gemini_text" {
                        Picker("MT Engine", selection: $backend.settings.mtModel) {
                            Text("MADLAD-400 3B int8").tag("madlad")
                            Text("Opus-MT Fallback").tag("opus-mt")
                        }
                        .onChange(of: backend.settings.mtModel) { _, _ in backend.pushSettings() }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Chunk Window")
                            Spacer()
                            Text("\(String(format: "%.1fs", backend.settings.chunkSeconds))")
                                .monospacedDigit()
                                .foregroundStyle(palette.neonCyan)
                        }
                        .font(.caption)
                        Slider(value: $backend.settings.chunkSeconds, in: 4...20, step: 1.0)
                            .tint(palette.neonCyan)
                            .onChange(of: backend.settings.chunkSeconds) { _, _ in backend.pushSettings() }
                    }
                }

                inspectorCard("GOOGLE AI STUDIO (FREE TIER)") {
                    let hasKey = !backend.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || backend.geminiConfiguredOnBackend
                    HStack(spacing: 6) {
                        if showGeminiKey {
                            TextField("Paste AI Studio API key...", text: $backend.geminiApiKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        } else {
                            SecureField("Paste AI Studio API key...", text: $backend.geminiApiKey)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }
                        Button {
                            showGeminiKey.toggle()
                        } label: {
                            Image(systemName: showGeminiKey ? "eye.slash" : "eye")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(hasKey ? palette.neonEmerald : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(hasKey ? "Key ready · Auto-fallback to local MLX" : "No key set · Using local MLX fallback")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("Auto-Rotate on 429", isOn: $backend.settings.geminiAutoRotate)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.caption)
                        .onChange(of: backend.settings.geminiAutoRotate) { _, _ in backend.pushSettings() }

                    Text(
                        backend.settings.geminiAutoRotate
                        ? "Chain: 3.5 Flash-Lite → 3.8 Flash → Hydrogen → Local MLX"
                        : "Chain: Selected model only → Local MLX"
                    )
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(backend.settings.geminiAutoRotate ? palette.neonCyan : .secondary)

                    if let fb = backend.fallbackNotice, !fb.isEmpty {
                        Text("Notice: \(fb)")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                }

                inspectorCard("APPLE SILICON TELEMETRY") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Chip").foregroundStyle(.secondary)
                            Text(appleChipName).lineLimit(1)
                        }
                        GridRow {
                            Text("Status").foregroundStyle(.secondary)
                            Text(backend.statusDetail).lineLimit(1)
                        }
                        GridRow {
                            Text("Audio Out").foregroundStyle(.secondary)
                            Text(backend.audioConnected ? "Active (44.1kHz)" : "Idle")
                                .foregroundStyle(backend.audioConnected ? palette.neonEmerald : .secondary)
                        }
                        GridRow {
                            Text("Backend RAM").foregroundStyle(.secondary)
                            Text(backend.rssMb > 0 ? "\(Int(backend.rssMb)) MB" : "—").monospacedDigit()
                        }
                        GridRow {
                            Text("Avg ASR").foregroundStyle(.secondary)
                            Text(backend.captions.isEmpty ? "—" : "\(Int(backend.avgAsrMs)) ms").monospacedDigit()
                        }
                        GridRow {
                            Text("Avg MT").foregroundStyle(.secondary)
                            Text(backend.captions.isEmpty ? "—" : "\(Int(backend.avgMtMs)) ms").monospacedDigit()
                        }
                        GridRow {
                            Text("Avg RTF").foregroundStyle(.secondary)
                            Text(backend.captions.isEmpty ? "—" : String(format: "%.3fx", backend.avgRtf)).monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                inspectorCard("APPLE SILICON BENCHMARK") {
                    Button {
                        backend.runBenchmark()
                    } label: {
                        HStack {
                            if backend.benchmarkRunning {
                                ProgressView().controlSize(.small)
                            }
                            Text(backend.benchmarkRunning ? "Benchmarking Apple Silicon..." : "Run Apple Silicon Benchmark")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(palette.accentGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!backend.backendReady || backend.benchmarkRunning)

                    if let bench = backend.benchmarkResult {
                        Text("Avg RTF: \(bench.avgRtf.map { String(format: "%.3fx", $0) } ?? "—") · RAM: \(Int(bench.rssMb)) MB")
                            .font(.caption.bold())
                            .foregroundStyle(palette.neonEmerald)
                        ForEach(bench.samples) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(row.sample).font(.caption.bold())
                                    Spacer()
                                    if let r = row.result {
                                        Text("\(String(format: "%.2fx", r.rtf))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.neonCyan)
                                    }
                                }
                                if let r = row.result {
                                    Text(r.englishText)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
            .padding(14)
        }
        .neonGlassCard(cornerRadius: 18)
    }

    private func inspectorCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .tracking(1.1)
                .foregroundStyle(palette.neonMagenta)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(palette.isDark ? 0.05 : 0.035))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.neonCyan.opacity(0.18), lineWidth: 0.7)
        )
    }

    private var statusPill: some View {
        let color: Color = switch backend.status {
        case "live": palette.neonEmerald
        case "connecting", "buffering", "loading_models", "reconnecting": .orange
        case "error": .red
        default: palette.neonCyan
        }
        return HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color, radius: 4)
            Text(backend.status.replacingOccurrences(of: "_", with: " ").uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.16))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 0.8))
    }
}

struct HolographicSpectrumView: View {
    let level: Double
    let peak: Double
    let palette: SciFiPalette
    private let barCount = 14

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<barCount, id: \.self) { idx in
                let centerWeight = 1.0 - abs(Double(idx) - Double(barCount - 1) / 2.0) / Double(barCount)
                let heightRatio = min(max(0.14, level * (0.55 + centerWeight * 0.75)), 1.0)
                let isHot = idx >= barCount - 3 && peak > 0.75
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(
                        isHot
                        ? AnyShapeStyle(palette.neonMagenta)
                        : AnyShapeStyle(
                            LinearGradient(
                                colors: [palette.neonCyan, palette.neonMagenta],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                    )
                    .opacity(level > 0.02 ? 0.92 : 0.25)
                    .frame(width: 5, height: max(5, CGFloat(heightRatio) * 28))
                    .animation(.easeOut(duration: 0.09), value: level)
            }
        }
    }
}
