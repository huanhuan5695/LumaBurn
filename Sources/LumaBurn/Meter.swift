import AVFoundation
import CryptoKit
import CDSupport

struct Measurement: Equatable {
    var waveform = [Float]()
    var digest = Data()
    var peak: Double?
    var loudness: Double?
    var energies = [Double]()

    // Absolute -70 LUFS gate, then a second gate 10 LU below the first mean.
    static func integrated(_ blocks: [Double]) -> Double? {
        let threshold = pow(10.0, (-70 + 0.691) / 10)
        let audible = blocks.filter { $0 > threshold }
        guard !audible.isEmpty else { return nil }
        let relative = audible.reduce(0,+) / Double(audible.count) / 10
        let kept = audible.filter { $0 > relative }
        return -0.691 + 10 * log10(kept.reduce(0,+) / Double(kept.count))
    }

    static func scan(_ url: URL, frames: Int, levels: Bool = true) throws -> Measurement {
        try Audio.validate(url, frames: frames)
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100) else {
            throw Problem("无法分配音频分析缓冲区")
        }
        var hash = SHA256(), meter = LBFilter(), peak = 0.0
        var waveform = [Float]()
        var localPeak = 0.0
        var hops = [Double](), blocks = [Double]()
        var total = 0, pending = 0, energy = 0.0
        while total < frames {
            try Task.checkCancellation()
            try file.read(into: buffer)
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.int16ChannelData?[0] else { throw Problem("音轨内容不完整") }
            hash.update(bufferPointer: UnsafeRawBufferPointer(start: data, count: count * 4))
            total += count
            if !levels { continue }
            var offset = 0
            while offset < count {
                let n = min(4410 - pending, count - offset)
                energy += lb_energy(&meter, data + 2 * offset, Int32(n), &localPeak)
                peak = max(peak,localPeak)
                pending += n
                offset += n
                if pending == 4410 {
                    waveform.append(Float(localPeak))
                    localPeak = 0
                    hops.append(energy)
                    if hops.count >= 4 { blocks.append(hops.suffix(4).reduce(0,+) / 17640) }
                    energy = 0
                    pending = 0
                }
            }
        }
        guard total == frames else { throw Problem("音轨长度发生变化") }
        if pending > 0 { waveform.append(Float(localPeak)) }
        return Measurement(waveform: waveform, digest: Data(hash.finalize()), peak: peak > 0 ? 20 * log10(peak) : nil,
                           loudness: integrated(blocks), energies: blocks)
    }
}

enum ListeningMode: String, CaseIterable {
    case original = "保持原音", car = "车载均衡", album = "整张专辑"

    func gains(for songs: [Song]) -> [Double] {
        let albumLevel = self == .album ? Measurement.integrated(songs.flatMap(\.meter.energies)) : nil
        // Adjust gain only. Keep 1 dB sample headroom and avoid boosting very quiet material excessively.
        let room = songs.map { -1 - ($0.meter.peak ?? -100) }
        let common = min(12, -16 - (albumLevel ?? -16), room.min() ?? 0)
        return songs.enumerated().map { i, song in
            switch self {
            case .original: return 0
            case .album: return albumLevel == nil ? 0 : common
            case .car:
                guard let level = song.meter.loudness else { return 0 }
                return min(12, -16 - level, room[i])
            }
        }
    }
}

extension Song {
    var levelText: String {
        meter.loudness.map { String(format: "%.1f LUFS", $0 + gain) } ?? "低于测量门限"
    }
    var gainText: String { String(format: "%+.1f dB", gain) }

    func adjusted(_ requested: Double, in folder: URL) throws -> Song {
        guard requested.isFinite, (-96...12).contains(requested) else { throw Problem("音量参数无效") }
        var updated = self
        updated.gain = 0
        updated.mix = nil
        updated.mixDigest = nil
        guard fades.valid else { throw Problem("淡入淡出参数无效") }
        guard abs(requested) > 0.0001 || fades.active else { return updated }
        let value = requested == 0 ? 0 : min(requested, -1 - (meter.peak ?? -100))
        let url = folder.appendingPathComponent(UUID().uuidString + ".wav")
        do {
            try Audio.applyGain(value, input: master, output: url, frames: frames, fades:fades)
            updated.mixDigest = try Measurement.scan(url, frames: frames, levels: false).digest
            updated.mix = url
            updated.gain = value
            return updated
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

extension Audio {
    static func applyGain(_ db: Double, input: URL, output: URL, frames: Int, fades: Fades = Fades()) throws {
        let source = try AVAudioFile(forReading: input)
        let dest = try AVAudioFile(forWriting: output, settings: pcm.settings)
        let factor = Float(pow(10, db / 20))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 16384) else { throw Problem("无法准备音频") }
        var written = 0
        while written < frames {
            try Task.checkCancellation()
            try source.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { throw Problem("音轨不完整") }
            for ch in 0..<2 {
                for i in 0..<Int(buffer.frameLength) { channels[ch][i] *= factor * fades.scale(written+i, frames:frames) }
            }
            try dest.write(from: buffer)
            written += Int(buffer.frameLength)
        }
    }
}
