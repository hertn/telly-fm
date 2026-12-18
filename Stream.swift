// One channel playing live: songs decoded back to back (gapless), the picture drawn per frame, both encoded by the
// Mac's own H.264/AAC encoders into HLS (fMP4) segments kept in memory. Starts when a TV tunes in, from the spot the
// wall clock says the "radio" is at; stops `idleStop` seconds after the last request.
import AVFoundation
import CoreMedia
import Foundation
import UniformTypeIdentifiers

let sampleRate = 48000
let chunk = sampleRate / fps          // audio frames per video frame (40 ms)
let segmentSeconds = 1.0              // short: a TV can start after 2 s of video
// 30 s listed: a TV that loses time (stalls) and falls further behind than this + its buffer gets BehindLiveWindow,
// and LiteTV then jumps back to live. The 180 s window (2026-12-12) let a TV sit a whole song behind, so Skip cut
// a song it hadn't reached yet (2026-12-16). The 404s of the old 48 s window came from dropping segments a player
// still had listed: keepAfterListed covers that.
let windowSegments = 30
let keepAfterListed = 30              // still served this long after leaving the playlist, for a player on an older copy
let lagLogAt = 10                     // log a TV fetching segments more than this many seconds behind the newest
// Small on purpose: what the TV has buffered is what Skip Song can't take back. 2026-12-14: was 16 s lead + TV
// 24 s behind the newest segment, so a skip took ~24 s.
let aheadSeconds = 3.0                // encoded ahead of real time; also the head start a new listener gets
let tvStart = 6.0                     // EXT-X-START: players start (and keep, live speed control) this far behind the newest segment
let tvDelay = tvStart + 0.5           // encoded to heard on the TV, about
let idleStop = 90.0
let debugTiming = ProcessInfo.processInfo.environment["TELLYFM_DEBUG"] != nil

/// One song's audio as 48 kHz stereo float, from `offset` seconds, with its Sound Check gain.
final class AudioSource {
    private let reader: AVAssetReader, output: AVAssetReaderTrackOutput, gain: Float
    private var pending: [Float] = [], idx = 0

    init(_ t: Track, offset: Double) throws {
        let asset = AVURLAsset(url: t.url)
        guard let track = asset.tracks(withMediaType: .audio).first else { throw NSError(domain: "TellyFM", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio"]) }
        reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: offset, preferredTimescale: 600), duration: .positiveInfinity)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? NSError(domain: "TellyFM", code: 2) }
        gain = Prefs.shared.settings.soundCheck ? t.gain : 1
    }

    /// fills `buf` (interleaved stereo) from frame `at`, up to `frames`; fewer = the song ended
    func read(into buf: inout [Float], at: Int, frames: Int) -> Int {
        var done = 0
        while done < frames {
            if idx >= pending.count {
                guard let sb = output.copyNextSampleBuffer(), let bb = CMSampleBufferGetDataBuffer(sb) else { break }
                let n = CMBlockBufferGetDataLength(bb) / 4
                pending = [Float](repeating: 0, count: n); idx = 0
                _ = pending.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) }
                continue
            }
            let n = min(frames - done, (pending.count - idx) / 2)
            let base = (at + done) * 2
            for k in 0..<(n * 2) { buf[base + k] = max(-1, min(1, pending[idx + k] * gain)) }  // shortcut: hard clip, no limiter; add one if boosted songs distort
            idx += n * 2; done += n
        }
        return done
    }
}

final class Stream: NSObject, AVAssetWriterDelegate {
    let slug: String
    private(set) var channel: Channel
    private let latest: () -> Channel?       // the channel as the last library reload left it
    private let lock = NSLock()
    private var lastSeen = Date()
    private var initSegment: Data?
    private var segments: [(n: Int, seconds: Double, data: Data)] = []
    private var nextN: Int
    /// the last segment number each channel used in this run of the app
    private static var lastN: [String: Int] = [:]
    private static let numberLock = NSLock()
    private var playing: Track?
    private var skipAsked = false
    /// per client IP: how many segments behind the newest its last fetch was, when, and when it was last logged
    private var lags: [String: (lag: Int, at: Date, logged: Date)] = [:]
    /// seconds each channel was moved ahead by Skip Song, so a restarted stream stays past the skipped songs
    /// (kept across restarts and updates, or a restart would bring the skipped song back)
    private static var shift = UserDefaults.standard.dictionary(forKey: "skipShift") as? [String: Double] ?? [:]
    var onStop: (() -> Void)?

    init(_ channel: Channel, latest: @escaping () -> Channel?) {
        self.channel = channel; self.slug = channel.slug; self.latest = latest
        // A restarted channel must not number its segments from 0 again: a TV still holding the old playlist would
        // see the sequence go backwards and stall. The wall clock (x2, ahead of the 1 segment a second) also covers
        // an app restart; lastN covers a quick restart in the same run.
        Stream.numberLock.lock()
        nextN = max(Int(Date().timeIntervalSince1970 - 1_700_000_000) * 2, (Stream.lastN[channel.slug] ?? -1) + 100)
        Stream.numberLock.unlock()
    }

    private var stopped = false
    /// marks it requested; false once the stream has stopped (the caller starts a new one)
    var hasStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    @discardableResult func touch() -> Bool { lock.lock(); defer { lock.unlock() }; if stopped { return false }; lastSeen = Date(); return true }
    var channelName: String { lock.lock(); defer { lock.unlock() }; return channel.name }
    /// a TV fetched it in the last few seconds (players ask every segment); a channel flipped past isn't watched,
    /// though it keeps running `idleStop` seconds in case someone flips back
    var watched: Bool { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(lastSeen) < 8 }
    var nowPlaying: Track? { lock.lock(); defer { lock.unlock() }; return playing }
    /// jump to the next song (heard on the TV after its few seconds of buffer)
    func skip() { lock.lock(); skipAsked = true; lock.unlock() }
    private var radioNow: Double {
        Stream.numberLock.lock(); defer { Stream.numberLock.unlock() }
        return Date().timeIntervalSince1970 + (Stream.shift[slug] ?? 0)
    }
    private var idle: Bool {  // once idle, stays stopped: touch() can't revive a stream that is shutting down
        lock.lock(); defer { lock.unlock() }
        if Date().timeIntervalSince(lastSeen) > idleStop { stopped = true }
        return stopped
    }

    func start() { Thread { self.run() }.start() }

    // MARK: HLS output

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        lock.lock(); defer { lock.unlock() }
        if segmentType == .initialization { initSegment = data; return }
        // the video track: audio cuts at AAC frames (0.981/1.003 s), so taking the longest track overstated every
        // segment by 0.26% and players drifted ~9 s an hour off the real stream until they stalled (2026-12-08)
        let secs = segmentReport?.trackReports.first { $0.mediaType == .video }?.duration.seconds ?? segmentSeconds
        segments.append((nextN, secs, data)); nextN += 1
        Stream.numberLock.lock(); Stream.lastN[slug] = nextN; Stream.numberLock.unlock()
        if segments.count > windowSegments + keepAfterListed { segments.removeFirst(segments.count - windowSegments - keepAfterListed) }
    }

    /// the live media playlist, or nil until there is enough to start on (2 segments)
    func playlist() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard initSegment != nil, segments.count >= 2 else { return nil }
        return mediaPlaylist(segments.suffix(windowSegments).map { ($0.n, $0.seconds) })
    }
    func initData() -> Data? { lock.lock(); defer { lock.unlock() }; return initSegment }
    func segment(_ n: Int, client: String = "?") -> Data? {
        lock.lock(); defer { lock.unlock() }
        let lag = (segments.last?.n ?? n) - n, now = Date()  // 1 s segments: segments behind = seconds behind
        var logged = lags[client]?.logged ?? .distantPast
        if lag > lagLogAt && now.timeIntervalSince(logged) > 60 { logged = now; log("\(channel.name): \(client) fetching \(lag) s behind the newest segment") }
        lags[client] = (lag, now, logged)
        return segments.first { $0.n == n }?.data
    }
    /// the most any TV watching now (fetched in the last 8 s) is behind the newest segment, in seconds. It hears
    /// at least this + its buffer behind, so a song shorter than that into it isn't on that TV yet.
    private var tvLag: Int {
        lock.lock(); defer { lock.unlock() }
        return lags.values.filter { Date().timeIntervalSince($0.at) < 8 }.map(\.lag).max() ?? 0
    }

    /// waits up to `timeout` s for the stream to have its first segments
    func ready(timeout: Double = 25) -> String? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let p = playlist() { return p }
            if hasStopped { return nil }   // e.g. no playable songs: don't hold the request (and a thread) for 25 s
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    // MARK: encoding loop

    private func run() {
        defer { lock.lock(); stopped = true; lock.unlock(); onStop?() }
        let w = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        w.outputFileTypeProfile = .mpeg4AppleHLS
        w.preferredOutputSegmentInterval = CMTime(seconds: segmentSeconds, preferredTimescale: 1)
        w.initialSegmentStartTime = .zero
        w.delegate = self
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: videoW, AVVideoHeightKey: videoH,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000, AVVideoExpectedSourceFrameRateKey: fps,
                                              AVVideoMaxKeyFrameIntervalKey: Int(segmentSeconds) * fps, AVVideoMaxKeyFrameIntervalDurationKey: segmentSeconds,
                                              AVVideoAllowFrameReorderingKey: false, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: Prefs.shared.settings.audioKbps * 1000,
            // low = the encoder's quicker search: ~2.5% less CPU per channel on an M4, 1.3 dB SNR at 192 kbps (2026-12-06)
            AVEncoderAudioQualityKey: AVAudioQuality.low.rawValue])
        vIn.expectsMediaDataInRealTime = true; aIn.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: videoW, kCVPixelBufferHeightKey as String: videoH,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferMetalCompatibilityKey as String: true])
        w.add(vIn); w.add(aIn)
        guard w.startWriting() else { log("\(channel.name): encoder failed: \(w.error?.localizedDescription ?? "?")"); return }
        w.startSession(atSourceTime: .zero)
        defer { w.cancelWriting() }
        guard let pool = adaptor.pixelBufferPool, let fmt = pcmFormat() else { return }

        var tracks = channel.order
        var (i, offset) = position(tracks, now: radioNow)
        var src: AudioSource?, screen: Screen!, songPos = 0.0, failures = 0, silent = 0  // silent: songs in a row that gave no audio
        var video: VideoLoop?
        let started = Date()
        var written: Int64 = 0
        func open(_ k: Int, _ off: Double) {
            i = k % tracks.count; songPos = off
            let t = tracks[i], n = tracks[(i + 1) % tracks.count]
            do { src = try AudioSource(t, offset: off); failures = 0 } catch {
                src = nil; failures += 1
                log("\(channel.name): skipped \(t.url.path): \(error.localizedDescription)")
            }
            let now = SongCard(title: t.title, artist: t.artist, length: t.seconds, cover: t.art())
            let nxt = SongCard(title: n.title, artist: n.artist, length: n.seconds, cover: n.art())
            let pick = Prefs.shared.look(for: slug)
            if pick.look == .video, let url = pick.video {
                if video?.url != url { video = VideoLoop(url) }
                if video == nil { log("\(channel.name): can't play video \(url.path)") }
            } else { video = nil }
            let wall = started.timeIntervalSince1970 + Double(written) / Double(sampleRate)
            switch pick.look {
            case .video where video != nil:
                screen = VideoScreen(now: now, next: nxt, offset: off, channel: channel.name, style: pick.style, loop: video!, wallStart: wall)
            case .centered, .side:
                screen = CardScreen(now: now, next: nxt, offset: off, channel: channel.name, style: pick.style, side: pick.look == .side)
            default:
                screen = CoverScreen(now: now, next: nxt, offset: off, channel: channel.name, style: pick.style)
            }
            lock.lock(); playing = t; lock.unlock()
        }
        func nextSong() {
            if let ch = latest(), ch.order.count > 0, ch.order.map(\.url) != tracks.map(\.url) {
                // playlist changed in Music: take the new list at this song change, its song from the top
                lock.lock(); channel = ch; lock.unlock(); tracks = ch.order
                open(position(tracks, now: radioNow).0, 0)
            } else { open(i + 1, 0) }
        }
        open(i, offset)

        var buf = [Float](repeating: 0, count: chunk * 2)
        // a screen hands back the same buffer when nothing changed; that frame is then not sent again (the last one
        // simply stays up longer), except once a second so each 1 s segment opens with a picture. Most of the time
        // only the bar moves, a couple of pixels a second, so the encoder sees a few frames a second instead of 25.
        var lastPx: CVPixelBuffer?, lastVideoSecond = -1
        // each step in its own autorelease pool: this thread has none, and frames/buffers would pile up (GBs)
        while !idle, autoreleasepool(invoking: { () -> Bool in
            let d0 = Date()
            lock.lock(); let skipNow = skipAsked; skipAsked = false; lock.unlock()
            // the TV hears our audio `tvDelay` s (more if it lags) after we encode it: in a song's first seconds it is
            // still on the one before, which ends by itself, so the skip is dropped then instead of skipping two
            let lagNow = skipNow ? tvLag : 0
            if skipNow && songPos <= tvDelay + Double(lagNow) && lagNow > 0 { log("\(channel.name): skip dropped, a TV is \(lagNow) s behind, still on the song before") }
            if skipNow && songPos > tvDelay + Double(lagNow) {
                Stream.numberLock.lock(); Stream.shift[slug, default: 0] += tracks[i].seconds - songPos
                UserDefaults.standard.set(Stream.shift, forKey: "skipShift"); Stream.numberLock.unlock()
                log("\(channel.name): skipped \(tracks[i].title)")
                nextSong()
            }
            guard let px = screen.render(pos: songPos, pool: pool) else { log("\(channel.name): no picture"); return false }
            var filled = 0
            while filled < chunk {
                let got = src?.read(into: &buf, at: filled, frames: chunk - filled) ?? 0
                filled += got; songPos += Double(got) / Double(sampleRate)
                if got > 0 { silent = 0 }
                if filled < chunk {
                    silent += 1
                    if failures > min(tracks.count, 20) || silent > min(tracks.count, 20) { log("\(channel.name): no playable songs"); return false }
                    nextSong()
                }
            }
            // the encoders keep up easily; wait while they are busy (appending to a busy input fails and ends the
            // channel), giving up only when nobody watches any more
            let d1 = Date()
            var waited = 0
            while !(vIn.isReadyForMoreMediaData && aIn.isReadyForMoreMediaData) {
                if waited % 200 == 199 && idle { return false }
                Thread.sleep(forTimeInterval: 0.005); waited += 1
            }
            let pts = CMTime(value: written, timescale: CMTimeScale(sampleRate))
            let second = Int(written / Int64(sampleRate))
            let sendVideo = px !== lastPx || second != lastVideoSecond
            if sendVideo { lastPx = px; lastVideoSecond = second }
            guard !sendVideo || adaptor.append(px, withPresentationTime: pts), let sb = audioBuffer(buf, fmt, pts), aIn.append(sb) else {
                log("\(channel.name): encoder stopped: \(w.error?.localizedDescription ?? "?")"); return false
            }
            written += Int64(chunk)
            if debugTiming && written % Int64(chunk * 25) == 0 { log(String(format: "render %.0f ms, wait %d, append %.0f ms", d1.timeIntervalSince(d0) * 1000, waited, Date().timeIntervalSince(d1) * 1000)) }
            // one clock for the whole stream, `aheadSeconds` in front of real time
            let ahead = Double(written) / Double(sampleRate) - Date().timeIntervalSince(started) - aheadSeconds
            if ahead > 0 { Thread.sleep(forTimeInterval: ahead) }
            return true
        }) {}
    }

    private func pcmFormat() -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                               mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var f: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
        return f
    }

    private func audioBuffer(_ buf: [Float], _ fmt: CMAudioFormatDescription, _ pts: CMTime) -> CMSampleBuffer? {
        let bytes = buf.count * 4
        var bb: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bb) == noErr,
              let block = bb else { return nil }
        _ = buf.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: buf.count / 2,
                                                             presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sb)
        return sb
    }
}

/// HLS media playlist for the segments in the window. START: players sit ~24 s behind the newest audio, so a Wi-Fi
/// hiccup doesn't empty their buffer (Music Radio lesson).
func mediaPlaylist(_ segs: [(n: Int, seconds: Double)]) -> String {
    let target = max(Int(segmentSeconds), segs.map { Int($0.seconds.rounded()) }.max() ?? 0)
    var out = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(target)", "#EXT-X-START:TIME-OFFSET=-\(Int(tvStart))",
               "#EXT-X-MEDIA-SEQUENCE:\(segs.first?.n ?? 0)", "#EXT-X-MAP:URI=\"init.mp4\""]
    for s in segs { out += [String(format: "#EXTINF:%.3f,", s.seconds), "\(s.n).m4s"] }
    return out.joined(separator: "\n") + "\n"
}

func log(_ s: String) {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    FileHandle.standardError.write("\(f.string(from: Date())) \(s)\n".data(using: .utf8)!)
}
