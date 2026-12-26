import Foundation

// Invalidate a completed review if the staged audio has been replaced or
// modified while the confirmation sheet was open.
struct CacheStamp: Equatable {
    let url: URL
    let inode: UInt64?
    let bytes: UInt64?
    let modified: Date?
    var valid: Bool { inode != nil && bytes != nil && modified != nil }

    init(_ url: URL) {
        self.url = url
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        inode = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value
        bytes = (attrs?[.size] as? NSNumber)?.uint64Value
        modified = attrs?[.modificationDate] as? Date
    }
}

struct LoudnessRange {
    struct Track {
        let number: Int
        let title: String
        let level: Double
    }
    let loudest: Track
    let quietest: Track
    var spread: Double { loudest.level - quietest.level }
    var formatted: String { String(format: "%.1f LU", spread) }
    var needsReview: Bool { spread >= 6 }

    init?(_ songs: [Song], gains: [Double]? = nil) {
        guard gains == nil || gains?.count == songs.count else { return nil }
        let levels = songs.enumerated().compactMap { i, song -> Track? in
            guard let level = song.meter.loudness else { return nil }
            return Track(number: i + 1, title: song.displayName, level: level + (gains?[i] ?? song.gain))
        }
        guard levels.count >= 2, let high = levels.max(by: { $0.level < $1.level }),
              let low = levels.min(by: { $0.level < $1.level }) else { return nil }
        loudest = high
        quietest = low
    }
}

struct Check: Identifiable {
    enum State { case pass, warning, blocked }
    let id: String
    let message: String
    let state: State
    let guidance: String?
    let levels: LoudnessRange?

    init(_ name: String, _ message: String, _ state: State = .pass, guidance: String? = nil, levels: LoudnessRange? = nil) {
        self.id = name
        self.message = message
        self.state = state
        self.guidance = guidance
        self.levels = levels
    }

    static func scan(_ plan: Plan, folder: URL) throws -> [Check] {
        var checks: [Check] = []
        var bad = [String](), missing = [String]()
        for (i, song) in plan.songs.enumerated() {
            try Task.checkCancellation()
            if !FileManager.default.isReadableFile(atPath: song.source.path) { missing.append(String(i+1)) }
            do {
                let scan = try Measurement.scan(song.wav, frames: song.frames, levels: false)
                if scan.digest != (song.mixDigest ?? song.meter.digest) { bad.append(String(i+1)) }
            } catch { bad.append(String(i+1)) }
        }
        try Task.checkCancellation()
        if bad.isEmpty {
            checks.append(Check("音频缓存", "\(plan.songs.count) 轨内容一致 · 44.1 kHz / 16 bit / 双声道"))
            do {
                _ = try Disc.layout(plan)
                checks.append(Check("音轨布局", "\(plan.blocks) 扇区 · 曲间停顿 \(plan.pauseSummary)"))
            } catch { checks.append(Check("音轨布局", error.localizedDescription, .blocked, guidance: "返回编辑，重新导入出错的曲目，再次体检。")) }
        } else { checks.append(Check("音频缓存", "第 \(bad.joined(separator: "、")) 轨异常", .blocked, guidance: "返回编辑，点击对应曲目的「CD 音质」→「从原文件重新生成」，然后再次体检。")) }
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            checks.append(Check("临时空间", "可用 " + storage(Int64(free)) + (free < 32_000_000 ? " · 空间紧张" : ""), free < 32_000_000 ? .warning : .pass,
                                guidance: free < 32_000_000 ? "请先释放 Mac 启动磁盘空间，再重新检查。" : nil))
        } else { checks.append(Check("临时空间", "系统未报告可用空间", .warning, guidance: "请在访达中检查启动磁盘的可用空间，再重新体检。")) }
        if !missing.isEmpty { checks.append(Check("原文件", "第 \(missing.joined(separator: "、")) 轨源文件不可读", .warning, guidance: "本次仍可用缓存刻录。请接回外置盘或将文件放回原位置，确保下次能恢复歌单。")) }
        let pairs = plan.duplicates.sorted { $0.key < $1.key }.map { "\($0.key + 1) 与 \($0.value + 1)" }
        if !pairs.isEmpty { checks.append(Check("重复音频", pairs.joined(separator: "、") + " 轨原音相同", .warning, guidance: "若重复添加了歌曲，返回编辑，点多余曲目右侧的 × 移除。想重复播放可直接继续。")) }
        let clipped = plan.songs.indices.filter { plan.songs[$0].clipped }.map { String($0 + 1) }
        if !clipped.isEmpty { checks.append(Check("削波风险", "第 \(clipped.joined(separator: "、")) 轨原音超出满刻度", .warning, guidance: "返回编辑，试听这些曲目的大音量段落。如有破音，请换用未失真的音源。")) }
        if let levels = LoudnessRange(plan.songs), levels.needsReview {
            checks.append(Check("响度差异", "相差 " + levels.formatted, .warning,
                                guidance: "切歌时音量可能忽大忽小。车载播放建议选「车载均衡」。想保留原有强弱，可直接继续。",
                                levels: levels))
        }
        let silences = plan.songs.indices.filter { plan.songs[$0].meter.quiet.longest >= 5 }.map { String($0 + 1) }
        if !silences.isEmpty {
            checks.append(Check("长静音", "第 " + silences.joined(separator:"、") + " 轨有连续 5 秒以上低电平", .warning,
                                guidance:"点击「CD 音质」左侧的波形图标，拖动试听并核对片头、片尾。"))
        }
        let quiet = plan.songs.indices.filter { plan.songs[$0].meter.loudness == nil }.map { String($0 + 1) }
        if !quiet.isEmpty {
            checks.append(Check("低响度", "第 \(quiet.joined(separator: "、")) 轨低于测量门限", .warning,
                                guidance: "返回编辑，点击曲目前的播放键试听。若整首无声，请检查源文件或换一份音源。"))
        }
        return checks
    }
}
