import Foundation

struct RadioStation: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let source: String
    let genre: String
    let frequency: String
    let location: String
}

struct StationsResponse: Codable {
    let stations: [RadioStation]
}

struct CaptionEntry: Identifiable, Codable, Equatable {
    let id: String
    let timestamp: String
    let stationId: String
    let stationName: String
    let durationS: Double
    let rawAsrText: String?
    let tonganText: String
    let englishText: String
    let asrMs: Double
    let normMs: Double?
    let mtMs: Double
    let totalMs: Double
    let rtf: Double
    let asrModel: String
    let asrLang: String
    let mtModel: String
    let pipelineMode: String?
    let fallbackReason: String?

    enum CodingKeys: String, CodingKey {
        case id, timestamp, rtf
        case stationId = "station_id"
        case stationName = "station_name"
        case durationS = "duration_s"
        case rawAsrText = "raw_asr_text"
        case tonganText = "tongan_text"
        case englishText = "english_text"
        case asrMs = "asr_ms"
        case normMs = "norm_ms"
        case mtMs = "mt_ms"
        case totalMs = "total_ms"
        case asrModel = "asr_model"
        case asrLang = "asr_lang"
        case mtModel = "mt_model"
        case pipelineMode = "pipeline_mode"
        case fallbackReason = "fallback_reason"
    }
}

struct PipelineSettings: Codable, Equatable {
    var pipelineMode: String = "tongan_smart"
    var geminiModel: String = "gemini-3.5-flash-lite"
    var geminiAutoRotate: Bool = false
    var asrModel: String = "large-v3"
    var asrLang: String = "mi"
    var mtModel: String = "madlad"
    var chunkSeconds: Double = 6.0

    enum CodingKeys: String, CodingKey {
        case pipelineMode = "pipeline_mode"
        case geminiModel = "gemini_model"
        case geminiAutoRotate = "gemini_auto_rotate"
        case asrModel = "asr_model"
        case asrLang = "asr_lang"
        case mtModel = "mt_model"
        case chunkSeconds = "chunk_seconds"
    }
}

struct HealthResponse: Codable {
    let ok: Bool
    let status: String
    let nowPlaying: String?
    let rssMb: Double?
    let geminiConfigured: Bool?

    enum CodingKeys: String, CodingKey {
        case ok, status
        case nowPlaying = "now_playing"
        case rssMb = "rss_mb"
        case geminiConfigured = "gemini_configured"
    }
}

struct BenchmarkSampleResult: Codable {
    let durationS: Double
    let rawAsrText: String?
    let tonganText: String
    let englishText: String
    let asrMs: Double
    let normMs: Double?
    let mtMs: Double
    let totalMs: Double
    let rtf: Double

    enum CodingKeys: String, CodingKey {
        case rtf
        case durationS = "duration_s"
        case rawAsrText = "raw_asr_text"
        case tonganText = "tongan_text"
        case englishText = "english_text"
        case asrMs = "asr_ms"
        case normMs = "norm_ms"
        case mtMs = "mt_ms"
        case totalMs = "total_ms"
    }
}

struct BenchmarkSampleRow: Codable, Identifiable {
    var id: String { sample }
    let sample: String
    let result: BenchmarkSampleResult?
}

struct BenchmarkResponse: Codable {
    let pipelineMode: String?
    let asrModel: String
    let asrLang: String
    let mtModel: String
    let avgRtf: Double?
    let rssMb: Double
    let samples: [BenchmarkSampleRow]

    enum CodingKeys: String, CodingKey {
        case samples
        case pipelineMode = "pipeline_mode"
        case asrModel = "asr_model"
        case asrLang = "asr_lang"
        case mtModel = "mt_model"
        case avgRtf = "avg_rtf"
        case rssMb = "rss_mb"
    }
}
