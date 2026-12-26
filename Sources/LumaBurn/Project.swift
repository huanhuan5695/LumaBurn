import Foundation
import DiscRecording
import AVFoundation

struct TrackInfo: Codable, Equatable {
    var title = ""
    var artist = ""
    var pause: Int?
    var albumName: String?

    static func from(_ url: URL) async -> TrackInfo {
        let name = url.deletingPathExtension().lastPathComponent
        let pair = name.components(separatedBy: " - ")
        var result = TrackInfo(title: pair.count > 1 ? pair.dropFirst().joined(separator: " - ") : name,
                               artist: pair.count > 1 ? pair[0] : "")
        let asset = AVURLAsset(url: url)
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            if item.commonKey == .commonKeyAlbumName { result.albumName = value }
            if item.commonKey == .commonKeyTitle { result.title = value }
            if item.commonKey == .commonKeyArtist { result.artist = value }
        }
        return result
    }
}

enum TextEncoding: String, Codable, CaseIterable {
    case off = "关闭", ascii = "英文 ASCII", japanese = "日文 Shift JIS"
    var encoding: String.Encoding { self == .japanese ? .shiftJIS : .ascii }
}

struct Album: Codable, Equatable {
    var title = ""
    var artist = ""
    var mode = TextEncoding.off

    func problem(_ tracks: [TrackInfo]) -> String? {
        guard mode != .off else { return nil }
        for (index, track) in ([TrackInfo(title: title, artist: artist)] + tracks).enumerated() {
            let label = index == 0 ? "专辑" : "第 \(index) 轨"
            if track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return label + "缺少标题" }
            for text in [track.title, track.artist] {
                guard text.rangeOfCharacter(from: .controlCharacters) == nil,
                      let data = text.data(using: mode.encoding, allowLossyConversion: false),
                      String(data: data, encoding: mode.encoding) == text else {
                    return label + "含有当前编码无法保留的字符，请修改或关闭 CD-Text。"
                }
                guard data.count <= 160 else { return label + "的标题或歌手超过 160 字节" }
            }
        }
        return nil
    }

    func block(_ tracks: [TrackInfo]) throws -> DRCDTextBlock? {
        guard mode != .off else { return nil }
        if let error = problem(tracks) { throw Problem(error) }
        guard let block = DRCDTextBlock(language: mode == .japanese ? "ja" : "en", encoding: mode.encoding.rawValue) else {
            throw Problem("无法创建 CD-Text")
        }
        let rows = [TrackInfo(title: title, artist: artist)] + tracks
        block.setTrackDictionaries(rows.map { [DRCDTextTitleKey: $0.title, DRCDTextPerformerKey: $0.artist] })
        let overflow = block.flatten()
        guard overflow == 0 else { throw Problem("CD-Text 将被截断 \(overflow) 字节，请缩短标题或歌手信息。") }
        return block
    }
}

struct Playlist: Codable, Equatable {
    let tracks: [String]
    let gap: Int
    let minutes: Int
    var info: [TrackInfo]?
    var fades: [Fades]?
    var gains: [Double]?
    var album: Album?
    var fingerprints: [Data]?
    var exportedAndReplaced: [Bool]?
    // Only the local recovery draft remembers where the user saved the playlist.
    var savedPlaylistPath: String?
    var discEnds: [Int]?
    var selectedDisc: Int?
    var ranges: [Range<Int>] {
        guard let discEnds else { return [] }
        var start = 0
        var result = [Range<Int>]()
        for end in discEnds {
            guard end > start, end <= tracks.count, end-start <= 99 else { return [] }
            result.append(start..<end)
            start = end
        }
        return start == tracks.count ? result : []
    }

    func validate() throws {
        guard discEnds == nil || ranges.indices.contains(selectedDisc ?? 0),
              !tracks.isEmpty, tracks.allSatisfy({ $0.hasPrefix("/") }),
              (0...5).contains(gap), [74,80].contains(minutes),
              info?.count ?? tracks.count == tracks.count,
              fades?.count ?? tracks.count == tracks.count,
              fades?.allSatisfy({ $0.valid }) != false,
              gains?.count ?? tracks.count == tracks.count,
              fingerprints?.count ?? tracks.count == tracks.count,
              exportedAndReplaced?.count ?? tracks.count == tracks.count,
              info?.allSatisfy({ (0...5).contains($0.pause ?? 0) }) != false,
              gains?.allSatisfy({ $0.isFinite && (-96...12).contains($0) }) != false else {
            throw Problem("歌单为空或参数无效，已保留当前歌单。")
        }
    }
}

struct DraftStore {
    let url: URL
    static var local: DraftStore {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return DraftStore(url: root.appendingPathComponent(Bundle.main.bundleIdentifier ?? "studio.lumaburn.mac")
            .appendingPathComponent("Draft.json"))
    }
    func load() throws -> Playlist? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let list = try JSONDecoder().decode(Playlist.self, from: Data(contentsOf: url))
        try list.validate()
        return list
    }
    func store(_ playlist: Playlist) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if playlist.tracks.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        } else {
            try JSONEncoder().encode(playlist).write(to: url, options: .atomic)
        }
    }
}

extension Plan {
    func pause(before index: Int) -> Int { index == 0 ? 0 : songs[index].info.pause ?? gap }
    var pauseSummary: String {
        songs.dropFirst().contains { $0.info.pause != nil } ? "逐曲设置 · 默认 \(gap) 秒" : "\(gap) 秒"
    }
    var duplicates: [Int:Int] {
        var seen = [Data:Int](), result = [Int:Int]()
        for (i, song) in songs.enumerated() where !song.meter.digest.isEmpty {
            if let first = seen[song.meter.digest] { result[i] = first }
            else { seen[song.meter.digest] = i }
        }
        return result
    }
}
