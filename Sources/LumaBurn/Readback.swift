import Foundation
import AVFoundation
import CDSupport

enum VerifyMode: String, CaseIterable {
    case toc = "曲目表", sample = "抽样回读", full = "完整回读"
}

struct Readback {
    let plan: Plan
    let mode: VerifyMode
    typealias Reader = (_ startSector: Int, _ length: Int) throws -> Data

    struct Alignment: Equatable {
        var offset = 0 // stereo frames, relative to the staged audio
        var swapped = false
    }
    struct Outcome {
        let compared: Int
        let skipped: Int
        let alignment: Alignment
        let retries: Int
        let mode: VerifyMode
        var summary: String {
            var detail = "已比对 \(compared) 帧，偏移 \(alignment.offset) 帧。"
            if skipped > 0 { detail += "盘片边缘 \(skipped) 帧无法覆盖。" }
            let coverage = skipped == 0 ? "100%" : String(format: "%.3f%%", floor(Double(compared) * 100000 / Double(compared+skipped)) / 1000)
            let scope = mode == .sample ? "每轨中间 1 秒" : "整盘覆盖率 " + coverage
            return scope + " · 重试 \(retries) 次\n" + detail
        }
    }

    static func deviceReader(_ name: String, plan: Plan, mode: VerifyMode,
                             update: @escaping (Double) -> Void) throws -> Outcome {
        guard name.range(of: "^disk[0-9]+$", options: .regularExpression) != nil else {
            throw Problem("系统未提供可读取的光盘节点")
        }
        let fd = Darwin.open("/dev/rdisk" + name.dropFirst(4), O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw Problem("无法只读打开光盘（\(String(cString: strerror(errno)))）") }
        defer { Darwin.close(fd) }
        return try Readback(plan: plan, mode: mode).compare(read: { start, count in
            var data = Data(count: count * 2352)
            let error = data.withUnsafeMutableBytes {
                lb_read_audio(fd, UInt32(start), UInt32(count), $0.baseAddress)
            }
            guard error == 0 else { throw Problem("扇区 \(start) 读取失败（\(String(cString: strerror(error)))）") }
            return data
        }, update: update)
    }

    private func swapped(_ bytes: Data) -> Data {
        var result = bytes
        result.withUnsafeMutableBytes { raw in
            let words = raw.bindMemory(to: UInt16.self)
            for i in words.indices { words[i] = words[i].byteSwapped }
        }
        return result
    }

    private func pcm(_ file: AVAudioFile, at frame: Int, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        if file.framePosition != frame { file.framePosition = AVAudioFramePosition(frame) }
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(count)) else {
            throw Problem("无法分配比对缓冲区")
        }
        var result = Data(capacity: count * 4)
        while result.count < count * 4 {
            try file.read(into: buf, frameCount: UInt32(count - result.count / 4))
            guard buf.frameLength > 0, let samples = buf.int16ChannelData?[0] else {
                throw Problem("本地音轨不完整，起点 \(frame) 帧")
            }
            result.append(Data(bytes: samples, count: Int(buf.frameLength) * 4))
        }
        return result
    }

    // Find one unambiguous, frame-aligned audio excerpt. Never re-align individual
    // tracks, which could conceal an inserted/dropped sector or a misplaced gap.
    private func alignment(_ read: Reader) throws -> Alignment {
        var base = 0
        for (i, song) in plan.songs.enumerated() {
            base += plan.pause(before: i) * 75
            let file = try AVAudioFile(forReading: song.wav, commonFormat: .pcmFormatInt16, interleaved: true)
            for position in [song.blocks / 2, song.blocks / 4, song.blocks * 3 / 4] {
                try Task.checkCancellation()
                let ref = try pcm(file, at: position * 588, count: 588)
                if ref.allSatisfy({ $0 == 0 }) { continue }
                let probe = try read(base + position - 4, 9)
                guard probe.count == 9 * 2352 else { throw Problem("读取长度不足") }
                for flip in [false, true] {
                    let data = flip ? swapped(probe) : probe
                    if let hit = data.range(of: ref), hit.lowerBound % 4 == 0 {
                        let shift = hit.lowerBound / 4 - 4 * 588
                        if shift == 0 || data.range(of: ref, in: (hit.lowerBound+1)..<data.endIndex) == nil {
                            return Alignment(offset: shift, swapped: flip)
                        }
                    }
                }
            }
            base += song.blocks
        }
        return Alignment()
    }

    func compare(read: Reader, update: (Double) -> Void = { _ in }) throws -> Outcome {
        guard plan.issue == nil, mode != .toc else { throw Problem("无法生成音频回读计划") }
        var retries = 0
        // One retry budget per request, including short reads and content mismatches.
        func readChecked(_ sector: Int, _ count: Int, location: String,
                         validate: (Data) -> String? = { _ in nil }) throws -> Data {
            var difference: String?
            for attempt in 0...3 {
                try Task.checkCancellation()
                if attempt > 0 { retries += 1 }
                do {
                    let bytes = try read(sector, count)
                    try Task.checkCancellation()
                    guard bytes.count == count * 2352 else { throw Problem("读取长度不足") }
                    if let problem = validate(bytes) { difference = problem; continue }
                    return bytes
                } catch is CancellationError { throw CancellationError() }
                catch {
                    if attempt == 3 {
                        throw Problem("\(location) · 扇区 \(sector) 读取失败，已重试 3 次。\n\(error.localizedDescription)", cause: .unreadable)
                    }
                }
            }
            throw Problem((difference ?? "音频差异") + " 已重试 3 次。", cause: .mismatch)
        }
        let match = try alignment { try readChecked($0, $1, location: "校准音频偏移") }
        let total = plan.blocks * 588
        var base = 0, compared = 0, skipped = 0
        for (index, song) in plan.songs.enumerated() {
            let file = try AVAudioFile(forReading: song.wav, commonFormat: .pcmFormatInt16, interleaved: true)
            let nextGap = index + 1 < plan.songs.count ? plan.pause(before: index+1) * 44100 : 0
            let length = song.blocks * 588 + nextGap
            let start = mode == .sample ? (song.frames - 44100) / 2 : 0
            let stop = mode == .sample ? start + 44100 : length
            var cursor = max(start, -base - match.offset)
            let limit = min(stop, total - base - match.offset)
            skipped += (cursor - start) + (stop - limit)
            var lastPercent = -1
            while cursor < limit {
                try Task.checkCancellation()
                let position = base + cursor + match.offset
                let sector = position / 588, intra = position % 588
                let count = min(limit - cursor, 32 * 588 - intra)
                let sectors = (intra + count + 587) / 588
                let audio = max(0, min(count, song.frames - cursor))
                var expected = try pcm(file, at: cursor, count: audio)
                if count > audio { expected.append(Data(count: (count-audio)*4)) }
                let label = "第 \(index+1) 轨 · " + song.displayName
                func location(_ frame: Int) -> String {
                    label + " " + timecode(Double(frame)/44100) + String(format: ".%02d", frame % 44100 / 441)
                }
                _ = try readChecked(sector, sectors, location: location(cursor)) { raw in
                    let data = match.swapped ? swapped(raw) : raw
                    let actual = data.subdata(in: intra*4..<(intra+count)*4)
                    guard expected != actual else { return nil }
                    let first = zip(expected, actual).prefix { $0 == $1 }.count / 4
                    return location(cursor + first) + " 附近与参考音频不一致（扇区 \((position+first)/588)）。"
                }
                cursor += count
                compared += count
                let percent = (cursor - start) * 100 / (stop - start)
                if percent != lastPercent {
                    update((Double(index) + Double(percent)/100) / Double(plan.songs.count))
                    lastPercent = percent
                }
            }
            base += length
        }
        return Outcome(compared: compared, skipped: skipped, alignment: match, retries: retries, mode: mode)
    }
}
