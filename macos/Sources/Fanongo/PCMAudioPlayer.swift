import AVFoundation
import Foundation

/// Streams live 44.1 kHz stereo float32 PCM over HTTP directly into AVAudioEngine.
/// Avoids AVPlayer HTTP Range/HEAD probing issues on infinite live streams.
final class PCMAudioPlayer: NSObject, URLSessionDataDelegate {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 44100,
        channels: 2,
        interleaved: false
    )!

    private let lock = NSLock()
    private var session: URLSession?
    private var dataTask: URLSessionDataTask?
    private var pendingBytes = Data()
    private var isRunning = false

    var onStatusChange: ((Bool, String?) -> Void)?

    var volume: Float = 0.85 {
        didSet { updateMixerVolume() }
    }

    var isMuted: Bool = false {
        didSet { updateMixerVolume() }
    }

    override init() {
        super.init()
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
    }

    private func updateMixerVolume() {
        engine.mainMixerNode.outputVolume = isMuted ? 0.0 : volume
    }

    func start(url: URL) {
        stop()

        lock.lock()
        pendingBytes.removeAll(keepingCapacity: true)
        isRunning = true
        lock.unlock()

        do {
            if !engine.isRunning {
                try engine.start()
            }
            updateMixerVolume()
            if !playerNode.isPlaying {
                playerNode.play()
            }
        } catch {
            onStatusChange?(false, "Audio engine error: \(error.localizedDescription)")
            return
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 0
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let task = s.dataTask(with: req)
        dataTask = task
        task.resume()
    }

    func stop() {
        lock.lock()
        isRunning = false
        pendingBytes.removeAll(keepingCapacity: false)
        lock.unlock()

        dataTask?.cancel()
        dataTask = nil
        session?.invalidateAndCancel()
        session = nil

        if playerNode.isPlaying {
            playerNode.stop()
        }
        playerNode.reset()
        if engine.isRunning {
            engine.pause()
        }
        onStatusChange?(false, nil)
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            onStatusChange?(false, "Audio stream HTTP \(http.statusCode)")
            completionHandler(.cancel)
            return
        }
        onStatusChange?(true, nil)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        pendingBytes.append(data)
        // 8 bytes per stereo float32 frame (4 bytes L + 4 bytes R)
        let bytesPerFrame = 8
        let usableBytes = (pendingBytes.count / bytesPerFrame) * bytesPerFrame
        guard usableBytes >= bytesPerFrame * 256 else {
            lock.unlock()
            return
        }
        let chunk = pendingBytes.prefix(usableBytes)
        pendingBytes.removeFirst(usableBytes)
        lock.unlock()

        let frameCount = AVAudioFrameCount(usableBytes / bytesPerFrame)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount

        guard let left = buffer.floatChannelData?[0],
              let right = buffer.floatChannelData?[1]
        else { return }

        chunk.withUnsafeBytes { rawBuf in
            let floats = rawBuf.bindMemory(to: Float.self)
            let count = Int(frameCount)
            for i in 0..<count {
                left[i] = floats[i * 2]
                right[i] = floats[i * 2 + 1]
            }
        }

        if !engine.isRunning {
            try? engine.start()
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
        playerNode.scheduleBuffer(buffer, completionHandler: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let active = isRunning
        lock.unlock()
        guard active, let error else { return }
        let nsErr = error as NSError
        if nsErr.code == NSURLErrorCancelled { return }
        onStatusChange?(false, "Audio stream disconnected: \(error.localizedDescription)")
    }
}
