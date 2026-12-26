import Foundation

/// Rebuild the *rendered* audio from the original files, checking both sides of
/// the gain stage. A saved playlist alone only fingerprints the unadjusted PCM.
struct DiscReference: Codable, Equatable {
    let playlist: Playlist
    let frames: [Int]
    let rendered: [Data]

    init(_ plan: Plan, playlist: Playlist) {
        self.playlist = playlist
        frames = plan.songs.map(\.frames)
        rendered = plan.songs.map { $0.mixDigest ?? $0.meter.digest }
    }

    var starts: [Int] {
        var position = 0
        return frames.indices.map { i in
            if i > 0 { position += (playlist.info?[i].pause ?? playlist.gap) * 75 }
            defer { position += (frames[i] + 587) / 588 }
            return position
        }
    }
    var blocks: Int { (starts.last ?? 0) + ((frames.last ?? 0) + 587) / 588 }
    var summary: String { "\(frames.count) 轨  ·  " + timecode(Double(blocks) / 75, roundUp: true) }
    var title: String {
        if let title = playlist.album?.title, !title.isEmpty { return title }
        if let title = playlist.info?.first?.title, !title.isEmpty { return title }
        return playlist.tracks.first.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "音乐 CD"
    }

    func validate() throws {
        try playlist.validate()
        guard frames.count == playlist.tracks.count, frames.count <= 99,
              frames.allSatisfy({ (176400...44100*60*100).contains($0) }),
              rendered.count == frames.count, rendered.allSatisfy({ $0.count == 32 }),
              playlist.fingerprints?.allSatisfy({ $0.count == 32 }) == true,
              blocks <= 450000 else { throw Problem("无法使用此记录，音轨资料不完整。") }
    }

    func prepare(in folder: URL, current: [Song]) throws -> Plan {
        try validate()
        var tracks: [Song] = []
        for i in frames.indices {
            try Task.checkCancellation()
            do {
                var song: Song
                if let cached = current.first(where: {
                    $0.frames == frames[i] && ($0.mixDigest ?? $0.meter.digest) == rendered[i]
                }) {
                    song = cached
                    guard try Measurement.scan(song.wav, frames: song.frames, levels: false).digest == rendered[i]
                    else { throw Problem("当前缓存已更改，请重新生成音轨。") }
                } else {
                    let url = URL(fileURLWithPath: playlist.tracks[i])
                    var original = try Audio.convert(url, into: folder)
                    original.fades = playlist.fades?[i] ?? Fades()
                    guard original.meter.digest == playlist.fingerprints?[i], original.frames == frames[i]
                    else { throw Problem("源音频已改变。") }
                    song = try original.adjusted(playlist.gains?[i] ?? 0, in: folder)
                    guard (song.mixDigest ?? song.meter.digest) == rendered[i]
                    else { throw Problem("重建音频和刻录时不一致。") }
                }
                song.info = playlist.info?[i] ?? TrackInfo()
                tracks.append(song)
            } catch is CancellationError { throw CancellationError() }
            catch { throw Problem("第 \(i+1) 轨「\(URL(fileURLWithPath: playlist.tracks[i]).lastPathComponent)」\(error.localizedDescription)\n请恢复原文件，或仅核对曲目表。") }
        }
        return Plan(songs: tracks, gap: playlist.gap, capacity: blocks)
    }
}

struct JobRecord: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case demo = "模拟", burn = "刻录", check = "验盘" }
    var id = UUID()
    var date = Date()
    let kind: Kind
    let reference: DiscReference
    let device: String
    let medium: String
    let checks: [String]
    var rate: String
    var sealed = false
    var success = false
    var tableStatus: String?
    var audioStatus: String?
    var stages: [String] {
        var lines = [String]()
        if sealed { lines.append("写入与封盘  已完成") }
        if let tableStatus { lines.append("曲目表  " + tableStatus) }
        if let audioStatus { lines.append("音频比对  " + audioStatus) }
        return lines
    }
    var result = "任务中断 · 结果未知"
    var details = "未收到完成报告，请检查光盘状态。"
    var report: String {
        ([date.formatted(), kind.rawValue + " · " + device + " · " + medium, reference.title,
          reference.summary + " · \(reference.blocks) 扇区", rate] + checks + stages + [result, details] +
            reference.playlist.tracks.enumerated().map { i, path in
                let title = reference.playlist.info?[i].title ?? ""
                return "\(i+1). " + (title.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : title)
            }).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct HistoryStore {
    let url: URL
    static var local: Self { Self(url: DraftStore.local.url.deletingLastPathComponent().appendingPathComponent("History.json")) }
    func load() throws -> [JobRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let records = try JSONDecoder().decode([JobRecord].self, from: Data(contentsOf: url))
        for record in records { try record.reference.validate() }
        return records
    }
    func save(_ records: [JobRecord]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: url, options: .atomic)
    }
}
