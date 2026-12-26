import Foundation
import AVFoundation

struct Problem: LocalizedError {
    let message: String
    enum Cause { case general, unreadable, mismatch }
    let cause: Cause
    init(_ message: String, cause: Cause = .general) { self.message = message; self.cause = cause }
    var errorDescription: String? { message }
}

struct SourceFormat: Equatable {
    let codec: String
    let rate: Double
    let channels: UInt32
    let bits: UInt32
    let isPCM: Bool
    let isLossy: Bool
    var matchesCD: Bool { isPCM && rate == 44100 && bits == 16 && channels == 2 }
    var rateText: String { (rate / 1000).formatted(.number.precision(.fractionLength(0...3))) + " kHz" }
    var summary: String {
        let depth = bits > 0 ? " · \(bits) bit" : ""
        return rateText + depth + (channels == 1 ? " · 单声道" : " · 双声道")
    }

    init(_ format: AVAudioFormat, extension ext: String) {
        let desc = format.streamDescription.pointee
        rate = format.sampleRate
        channels = format.channelCount
        bits = desc.mBitsPerChannel
        isPCM = desc.mFormatID == kAudioFormatLinearPCM
        switch desc.mFormatID {
        case kAudioFormatLinearPCM: codec = "\(ext.uppercased()) · PCM"; isLossy = false
        case kAudioFormatAppleLossless: codec = "ALAC"; isLossy = false
        case kAudioFormatFLAC: codec = "FLAC"; isLossy = false
        case kAudioFormatMPEGLayer3: codec = "MP3"; isLossy = true
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2:
            codec = "AAC"; isLossy = true
        default: codec = ext.uppercased(); isLossy = false
        }
    }
}

struct Song: Identifiable, Equatable {
    var id = UUID()
    let source: URL
    let master: URL
    var wav: URL { mix ?? master }
    var meter = Measurement()
    var mix: URL?
    var mixDigest: Data?
    var fades = Fades()
    var gain = 0.0
    var info = TrackInfo()
    var exportedAndReplaced = false
    func discard() {
        try? FileManager.default.removeItem(at: master)
        if let mix { try? FileManager.default.removeItem(at: mix) }
    }
    let frames: Int
    let clipped: Bool
    let sourceBytes: Int64?
    let original: SourceFormat
    var name: String { source.deletingPathExtension().lastPathComponent }
    var displayName: String {
        guard !info.title.isEmpty else { return name }
        return info.artist.isEmpty ? info.title : info.artist + " - " + info.title
    }
    var seconds: Double { Double(frames) / 44100 }
    var blocks: Int { (frames + 587) / 588 }
}

struct Plan {
    let songs: [Song]
    let gap: Int
    let capacity: Int
    var musicSeconds: Double { Double(songs.reduce(0) { $0 + $1.frames }) / 44100 }
    var sourceBytes: Int64? {
        var sum: Int64 = 0
        for song in songs {
            guard let bytes = song.sourceBytes else { return nil }
            sum += bytes
        }
        return sum
    }
    var audioBytes: Int64 { Int64(blocks) * 2352 }
    var capacityBytes: Int64 { Int64(capacity) * 2352 }
    var blocks: Int { songs.indices.reduce(0) { $0 + songs[$1].blocks + pause(before: $1) * 75 } }
    var issue: String? {
        if songs.isEmpty { return "请先添加音乐" }
        if songs.count > 99 { return "超过 99 轨，请移除部分曲目" }
        if let short = songs.first(where: { $0.frames < 4 * 44100 }) {
            return "《\(short.name)》不足 4 秒，请移除或合并"
        }
        if blocks > capacity { return "超出 " + timecode(Double(blocks - capacity) / 75, roundUp: true) + "，请减少曲目或缩短间隔" }
        return nil
    }
}

func storage(_ bytes: Int64?) -> String {
    guard let bytes, bytes >= 0 else { return "未报告" }
    if bytes < 1000 { return "\(bytes) B" }
    if bytes < 1_000_000 { return String(format: "%.1f kB", Double(bytes) / 1000) }
    if bytes < 1_000_000_000 { return String(format: "%.2f MB", Double(bytes) / 1_000_000) }
    return String(format: "%.2f GB", Double(bytes) / 1_000_000_000)
}

func timecode(_ seconds: Double, roundUp: Bool = false) -> String {
    let n = max(0, Int(roundUp ? ceil(seconds) : floor(seconds)))
    return String(format: "%02d:%02d", n / 60, n % 60)
}

enum Audio {
    static let formats = ["mp3", "wav", "wave", "m4a", "aac", "aif", "aiff", "aifc", "flac", "caf", "alac"]
    static let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true)!
    static let stereo = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!

    static func expand(_ urls: [URL]) throws -> [URL] {
        var result = [URL]()
        for url in urls {
            try Task.checkCancellation()
            guard url.isFileURL else { throw Problem("仅支持本地文件") }
            let attrs = try url.resourceValues(forKeys: [.isDirectoryKey])
            if attrs.isDirectory == true {
                var files = [URL]()
                var failure: Error?
                guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, e in failure = e; return false })
                else { throw Problem("无法读取文件夹") }
                for case let file as URL in walker {
                    try Task.checkCancellation()
                    if formats.contains(file.pathExtension.lowercased()),
                       try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                        files.append(file)
                    }
                }
                if let failure { throw failure }
                result += files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            } else { result.append(url) }
        }
        guard !result.isEmpty else { throw Problem("没有找到支持的音频文件") }
        return result
    }

    static func convert(_ url: URL, into directory: URL) throws -> Song {
        var song = try render(url, into: directory)
        do {
            song.meter = try Measurement.scan(song.wav, frames: song.frames)
            song.info = TrackInfo(title: song.name)
            return song
        } catch {
            try? FileManager.default.removeItem(at: song.wav)
            throw error
        }
    }

    static func validate(_ url: URL, frames: Int) throws {
        let file = try AVAudioFile(forReading: url)
        guard file.fileFormat.commonFormat == .pcmFormatInt16, file.fileFormat.sampleRate == 44100,
              file.fileFormat.channelCount == 2, file.length == frames, frames > 0 else {
            throw Problem("音频规格或长度不符合音乐 CD 要求，请从原文件重新生成音轨。")
        }
    }

    // The staging file is already a complete CD-quality WAV. Export without re-encoding.
    @discardableResult
    static func exportWAV(_ song: Song, to destination: URL, protecting sources: [URL],
                          replaceExisting: Bool = true) throws -> Measurement {
        guard !song.exportedAndReplaced else { throw Problem("这首歌已导出并替换，无需重复导出。") }
        let dest = destination.standardizedFileURL.resolvingSymlinksInPath()
        let originalPaths = sources + [song.source, song.master, song.wav]
        let destID = try? dest.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        for source in originalPaths {
            let sourceID = try? source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            if dest == source.standardizedFileURL.resolvingSymlinksInPath() ||
                (destID != nil && destID?.isEqual(sourceID) == true) {
                throw Problem("请另选文件名，不能覆盖歌单中的原文件。")
            }
        }
        try validate(song.wav, frames: song.frames)
        let fm = FileManager.default
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        try fm.copyItem(at: song.wav, to: temporary)
        defer { try? fm.removeItem(at: temporary) }
        let measured = try Measurement.scan(temporary, frames: song.frames)
        guard measured.digest == (song.mixDigest ?? song.meter.digest) else {
            throw Problem("导出音频与已准备的音轨不一致，请从原文件重新生成音轨。")
        }
        try Task.checkCancellation()
        if replaceExisting && fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: destination)
        }
        return measured
    }

    private static func render(_ url: URL, into directory: URL) throws -> Song {
        let input = try AVAudioFile(forReading: url)
        let original = SourceFormat(input.fileFormat, extension: url.pathExtension)
        let sourceSize = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize
        let format = input.processingFormat
        guard (1...2).contains(format.channelCount) else { throw Problem("请先将多声道音频转换成双声道") }
        let estimate = Double(input.length) * 44100 / format.sampleRate
        guard estimate.isFinite, estimate <= 81 * 60 * 44100 else { throw Problem("单曲超过一张 CD 的容量") }
        if let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free < Int(estimate * 4) + 32_000_000 { throw Problem("本机临时空间不足") }
        let dest = directory.appendingPathComponent(UUID().uuidString + ".wav")
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: dest) } }
        guard let converter = AVAudioConverter(from: format, to: stereo),
              let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384),
              let target = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 16384)
        else { throw Problem("此音频无法转换") }
        if format.sampleRate != 44100 {
            converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        }
        if format.channelCount == 1 { converter.channelMap = [0, 0] }
        let output = try AVAudioFile(forWriting: dest, settings: pcm.settings)
        var count = 0, clipped = false
        while true {
            try Task.checkCancellation()
            var error: NSError?
            var readError: Error?
            let status = converter.convert(to: target, error: &error) { requested, flag in
                if input.framePosition >= input.length { flag.pointee = .endOfStream; return nil }
                do {
                    try input.read(into: source, frameCount: min(source.frameCapacity, requested))
                    if source.frameLength > 0 {
                        flag.pointee = .haveData
                        return source
                    }
                } catch { readError = error }
                flag.pointee = .endOfStream
                return nil
            }
            if let readError { throw Problem("读取第 \(input.framePosition) 帧失败：\(readError.localizedDescription)") }
            if let error { throw error }
            guard status != .error else { throw Problem("解码失败") }
            if target.frameLength > 0 {
                let size = Int(target.frameLength)
                for ch in 0..<2 {
                    let samples = target.floatChannelData![ch]
                    for i in 0..<size {
                        guard samples[i].isFinite else { throw Problem("发现无效采样") }
                        if abs(samples[i]) > 1 { clipped = true }
                    }
                }
                try output.write(from: target)
                count += size
                guard count <= 81 * 60 * 44100 else { throw Problem("单曲过长") }
            }
            if status == .endOfStream { break }
            if target.frameLength == 0 { throw Problem("音频解码意外中断") }
        }
        guard count > 0, Double(count) + 4410 >= estimate else { throw Problem("音频为空或不完整") }
        complete = true
        return Song(source: url, master: dest, frames: count, clipped: clipped, sourceBytes: sourceSize.map(Int64.init), original: original)
    }

    // A single rendered transition keeps gap preview independent of UI timer jitter.
    static func transition(_ a: Song, _ b: Song, gap: Int, to url: URL) throws {
        let out = try AVAudioFile(forWriting: url, settings: pcm.settings)
        func excerpt(_ song: Song, tail: Bool) throws {
            let input = try AVAudioFile(forReading: song.wav)
            let count = min(5 * 44100, song.frames)
            if tail { input.framePosition = input.length - Int64(count) }
            let buf = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: UInt32(count))!
            var remaining = count
            while remaining > 0 {
                try input.read(into: buf, frameCount: UInt32(remaining))
                guard buf.frameLength > 0 else { throw Problem("衔接音频不完整") }
                try out.write(from: buf)
                remaining -= Int(buf.frameLength)
            }
        }
        try excerpt(a, tail: true)
        let silence = gap * 44100 + a.blocks * 588 - a.frames
        if silence > 0 {
            let buf = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: UInt32(silence))!
            buf.frameLength = buf.frameCapacity
            for ch in 0..<2 { memset(buf.floatChannelData![ch], 0, silence * 4) }
            try out.write(from: buf)
        }
        try excerpt(b, tail: false)
    }
}
