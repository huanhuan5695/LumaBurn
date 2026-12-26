import PDFKit
import Testing
import Foundation
import AVFoundation
import DiscRecording
@testable import LumaBurn

private func dummy(_ frames: Int) -> Song {
    let url = URL(fileURLWithPath: "/example.wav")
    return Song(source: url, master: url, frames: frames, clipped: false, sourceBytes: 10000, original: SourceFormat(Audio.pcm, extension: "wav"))
}

@Test func boundaries() {
    #expect(dummy(588).blocks == 1)
    #expect(dummy(589).blocks == 2)
    let audio = dummy(44100 * 5)
    let plan = Plan(songs: [audio,audio],gap: 2,capacity: 900)
    #expect(plan.blocks == 900)
    #expect(plan.issue == nil)
    #expect(Plan(songs: [audio,audio],gap: 2,capacity: 899).issue != nil)
    #expect(Plan(songs: [dummy(44100 * 4 - 1)],gap: 0,capacity: 900).issue != nil)
    #expect(Plan(songs: Array(repeating: audio,count: 99),gap: 0,capacity: 360000).issue == nil)
    #expect(Plan(songs: Array(repeating: audio,count: 100),gap: 0,capacity: 360000).issue != nil)
    #expect(Disc.compareTOC(plan,starts:[0,525],modes:[0,0],end:900).contains("通过"))
    #expect(Disc.compareTOC(plan,starts:[0,524],modes:[0,0],end:900).contains("不符"))
    #expect(Disc.compareTOC(plan,starts:[0,525],modes:[0,0],end:899).contains("不符"))
}

private func fixture(_ directory: URL, hz: Double, channels: UInt32) throws -> URL {
    let url = directory.appendingPathComponent("测试 \(hz).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: hz,channels: channels)!
    let file = try AVAudioFile(forWriting:url, settings:AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:hz,channels:channels,interleaved:true)!.settings)
    let buf = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:UInt32(hz)*5)!
    buf.frameLength = buf.frameCapacity
    for ch in 0..<Int(channels) {
        for i in 0..<Int(buf.frameLength) { buf.floatChannelData![ch][i] = 0.2 * sin(Float(i)*0.02) * (ch == 0 ? 1 : -1) }
    }
    try file.write(from:buf)
    return url
}

@Test func convertAndLayout() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    for hz in [44100.0, 48000.0, 96000.0] {
        let url = try fixture(directory,hz:hz,channels:hz == 48000 ? 1 : 2)
        let song = try Audio.convert(url,into:directory)
        let actualSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect(song.sourceBytes == actualSize.map(Int64.init))
        #expect(abs(song.frames - 220500) <= 1)
        let file = try AVAudioFile(forReading:song.wav)
        #expect(file.fileFormat.commonFormat == .pcmFormatInt16)
        #expect(file.fileFormat.sampleRate == 44100)
        #expect(file.fileFormat.channelCount == 2)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,frameCapacity:1024)!
        try file.read(into:buf)
        let left = buf.floatChannelData![0][100]
        let right = buf.floatChannelData![1][100]
        #expect(abs(Double(left) - 0.2 * sin(2 * hz / 44100)) < 0.005)
        #expect(abs(left - (hz == 48000 ? right : -right)) < 0.001)
        let tracks = try Disc.layout(Plan(songs:[song,song],gap:0,capacity:360000))
        #expect(tracks.count == 2)
        #expect(tracks[0].preGap().sectors() == 150)
        #expect(tracks[1].preGap().sectors() == 0)
        let preview = directory.appendingPathComponent("preview.wav")
        try Audio.transition(song,song,gap:2,to:preview)
        let previewFile = try AVAudioFile(forReading:preview)
        #expect(abs(Int(previewFile.length) - 12 * 44100) < 588)
    }
    let broken = directory.appendingPathComponent("broken.mp3")
    try Data("not music".utf8).write(to: broken)
    #expect(throws: (any Error).self) { try Audio.convert(broken,into:directory) }
}

@Test @MainActor func simulationAndCancellation() async throws {
    let model = Studio()
    defer { model.cleanup() }
    #expect(model.simulated)
    model.review()
    #expect(model.panel == nil)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    model.add([try fixture(dir,hz:44100,channels:2),try fixture(dir,hz:48000,channels:1)])
    for _ in 0..<50 where model.busy { try await Task.sleep(for:.milliseconds(100)) }
    try #require(model.songs.count == 2)
    let first = model.songs[0]
    model.move(0,to:1)
    #expect(model.songs[1] == first)
    model.selectedDrive = "nonexistent"
    model.review()
    #expect(model.panel == nil)
    model.selectedDrive = ""
    model.review()
    #expect(model.panel == .review)
    for _ in 0..<150 where model.checking { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.canBegin)
    model.begin()
    #expect(model.running)
    model.cancel()
    #expect(model.panel == .report && !model.reportOK)
    model.panel = nil
    model.review()
    for _ in 0..<150 where model.checking { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.canBegin)
    model.begin()
    for _ in 0..<85 where model.running { try await Task.sleep(for:.milliseconds(100)) }
    #expect(model.result == "模拟完成")
    #expect(model.reportOK)
    model.clear()
    #expect(!FileManager.default.fileExists(atPath:first.wav.path))
}

@Test func speedValuesAndTelemetry() {
    #expect(CDRate.choices([0, -1, 65535, 1411.2, 705.6, 1411.2]) == [705.6, 1411.2])
    #expect(CDRate.label(1411.2) == "8× · 1411 kB/s")
    #expect(CDRate.estimate(blocks: 75 * 4800, rate: CDRate.one * 8) == "10:00")
    #expect(CDRate.estimate(blocks: 75 * 4800, rate: 0) == nil)
    var state: [AnyHashable:Any] = [DRStatusStateKey: DRStatusStateTrackWrite,
                                     DRStatusProgressInfoKey: [DRStatusProgressCurrentKPS: 1100.5, DRStatusProgressCurrentXFactor: 6]]
    #expect(CDRate.current(state) == 1100.5)
    state[DRStatusProgressInfoKey] = [DRStatusProgressCurrentXFactor: 6]
    #expect(CDRate.current(state) == CDRate.one * 6)
    state[DRStatusStateKey] = DRStatusStateFinishing
    #expect(CDRate.current(state) == nil)
}

@Test @MainActor func demoSpeedIsolation() {
    let studio = Studio()
    defer { studio.cleanup() }
    studio.songs = [dummy(44100 * 96)]
    studio.speed = CDRate.one * 8
    studio.refresh()
    #expect(studio.estimatedTime == "00:12")
    studio.review()
    #expect(studio.jobRate == 8 * CDRate.one)
    studio.panel = nil
    studio.selectedDrive = "missing"
    #expect(studio.speed == 0)
    #expect(studio.rateOptions.isEmpty)
    #expect(studio.problem != nil)
}

@Test func discSpecificRates() {
    let teac: [NSNumber] = [705, 1764, 2822, 4233]
    var status: [AnyHashable: Any] = [DRDeviceMediaInfoKey: [DRDeviceBurnSpeedsKey: teac]]
    let rates = CDRate.supportedRates(in: status)
    #expect(rates == [705, 1764, 2822, 4233])
    #expect(rates.map(CDRate.label) == ["4× · 705 kB/s", "10× · 1764 kB/s", "16× · 2822 kB/s", "24× · 4233 kB/s"])
    status[DRDeviceBurnSpeedsKey] = [1411]
    #expect(CDRate.supportedRates(in: status) == rates)
    status[DRDeviceMediaInfoKey] = [DRDeviceBurnSpeedsKey: [NSNumber]()]
    #expect(CDRate.supportedRates(in: status).isEmpty)
    status[DRDeviceMediaInfoKey] = nil
    #expect(CDRate.supportedRates(in: status) == [1411])
    #expect(CDRate.supportedRates(in: [:]).isEmpty)
}

@Test func playlistSizes() {
    let titles = [dummy(44100 * 18), dummy(44100 * 22), dummy(44100 * 26), dummy(44100 * 30)]
    let list = Plan(songs: titles, gap: 2, capacity: 359847)
    #expect(list.musicSeconds == 96)
    #expect(list.sourceBytes == 40000)
    #expect(list.audioBytes == 102 * 176400)
    #expect(storage(list.audioBytes) == "17.99 MB")
    #expect(storage(list.capacityBytes) == "846.36 MB")
    let joined = Plan(songs: titles, gap: 0, capacity: 359847)
    #expect(joined.musicSeconds == list.musicSeconds)
    #expect(joined.audioBytes == list.audioBytes - 6 * 176400)
    #expect(joined.sourceBytes == list.sourceBytes)
    #expect(Plan(songs: [dummy(589)], gap: 2, capacity: 100).audioBytes == 4704)
    #expect(Plan(songs: [], gap: 2, capacity: 100).sourceBytes == 0)
}

@Test func reportedCapacity() {
    let blank = DiscSpace(media: [DRDeviceMediaTypeKey: DRDeviceMediaTypeCDR], free: 359847, blank: true)
    #expect(storage(blank.dataBytes) == "736.97 MB")
    #expect(storage(blank.audioBytes) == "846.36 MB")
    let partial = DiscSpace(media: [DRDeviceMediaClassKey: DRDeviceMediaClassDVD, DRDeviceMediaBlocksUsedKey: 100], free: 900, blank: false)
    #expect(partial.totalBlocks == 1000)
    #expect(partial.audioBytes == nil)
    let closed = DiscSpace(media: [DRDeviceMediaBlocksUsedKey: 100], free: 0, blank: false)
    #expect(closed.totalBlocks == nil)
    let rw = DiscSpace(media: [DRDeviceMediaBlocksOverwritableKey: 200], free: 0, blank: false)
    #expect(rw.totalBlocks == 200)
}

private func samples(_ url: URL) throws -> Data {
    let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatInt16,interleaved:true)
    let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:8192)!
    var result = Data()
    while result.count < file.length * 4 {
        try file.read(into:buffer)
        try #require(buffer.frameLength > 0)
        result.append(Data(bytes:buffer.int16ChannelData![0], count:Int(buffer.frameLength)*4))
    }
    return result
}

@Test func nativePCMAndExport() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let original = try fixture(dir,hz:44100,channels:2)
    let before = try Data(contentsOf:original)
    let song = try Audio.convert(original,into:dir)
    #expect(song.original.matchesCD)
    #expect(song.original.bits == 16)
    let a = try samples(original)
    let b = try samples(song.wav)
    #expect(a == b)
    let dest = dir.appendingPathComponent("导出.wav")
    try Audio.exportWAV(song,to:dest,protecting:[])
    try Audio.validate(dest,frames:song.frames)
    #expect(FileManager.default.contentsEqual(atPath:dest.path,andPath:song.wav.path))
    #expect(throws: Problem.self) { try Audio.exportWAV(song,to:original,protecting:[]) }
    #expect(throws: Problem.self) { try Audio.exportWAV(song,to:dest,protecting:[dest]) }
    let alias = dir.appendingPathComponent("linked.wav")
    try FileManager.default.linkItem(at:original,to:alias)
    #expect(throws: Problem.self) { try Audio.exportWAV(song,to:alias,protecting:[]) }
    let after = try Data(contentsOf:original)
    #expect(before == after)
}

@Test @MainActor func replaceOnlyOneTrack() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let model = Studio()
    defer { model.cleanup() }
    let one = try Audio.convert(fixture(dir,hz:48000,channels:1),into:dir)
    let two = try Audio.convert(fixture(dir,hz:44100,channels:2),into:dir)
    model.songs = [one,two]
    #expect(!one.original.matchesCD)
    #expect(one.original.rate == 48000)
    #expect(one.original.channels == 1)
    try await model.reconvert(one)
    let replacement = model.songs[0]
    #expect(replacement.id == one.id && replacement.wav != one.wav)
    #expect(!FileManager.default.fileExists(atPath:one.wav.path))
    #expect(model.songs[1] == two)
    try FileManager.default.removeItem(at:one.source)
    do { try await model.reconvert(replacement); Issue.record("源文件缺失时不应替换缓存") }
    catch { #expect(model.songs[0] == replacement) }
    try Audio.validate(replacement.wav,frames:replacement.frames)
}

private func workFolder() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@MainActor private func settle(_ studio: Studio) async throws {
    for _ in 0..<300 where !studio.loading.isEmpty || studio.checking { try await Task.sleep(for: .milliseconds(20)) }
    #expect(studio.loading.isEmpty && !studio.checking)
}

@Test @MainActor func restoreWithLevelsAndMissingSource() async throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let draft = DraftStore(url: dir.appendingPathComponent("test.json"))
    let url = try fixture(dir, hz: 44100, channels: 2)
    let copy = dir.appendingPathComponent("renamed.wav")
    try FileManager.default.copyItem(at: url, to: copy)
    let a = Studio(draft: draft)
    a.add([url,copy])
    try await settle(a)
    try #require(a.songs.count == 2)
    #expect(a.plan.duplicates == [1:0])
    a.move(1, to: 0)
    a.gap = 1
    a.minutes = 74
    a.edit(Album(title: "Mix", artist: "Luma", mode: .ascii),
           tracks: [TrackInfo(title:"One"), TrackInfo(title:"Two", pause: 3)])
    a.apply(.car)
    try await settle(a)
    let saved = a.snapshot
    #expect(a.songs[0].gain != 0)
    #expect(a.plan.blocks == 975)
    let layout = try Disc.layout(a.plan)
    #expect(layout[1].preGap().sectors() == 225)
    #expect(Disc.compareTOC(a.plan, starts: [0,600], modes: [0,0], end: 975).contains("通过"))
    try await Task.sleep(for: .milliseconds(400))
    #expect(try draft.load() == saved)
    a.cleanup()

    let b = Studio(draft: draft)
    #expect(b.savedDraft == saved && b.songs.isEmpty)
    b.restoreDraft()
    try await settle(b)
    #expect(b.snapshot == saved && b.simulated && b.speed == 0)
    b.cleanup()

    try FileManager.default.removeItem(at: copy)
    let c = Studio(draft: draft)
    c.restoreDraft()
    try await settle(c)
    #expect(c.songs.isEmpty && c.notice != nil)
    c.cleanup()
    #expect(try draft.load() == saved)
}

@Test func playlistCompatibilityAndBounds() throws {
    let previous = Data(#"{"tracks":["/demo.wav"],"gap":2,"minutes":80}"#.utf8)
    let old = try JSONDecoder().decode(Playlist.self, from: previous)
    try old.validate()
    var invalid = old
    invalid.gains = [Double.infinity]
    #expect(throws: Problem.self) { try invalid.validate() }
    invalid.info = [TrackInfo(title:"Track",pause:Int.max)]
    invalid.gains = nil
    #expect(throws: Problem.self) { try invalid.validate() }
}

@Test @MainActor func corruptedCacheBlocksStart() async throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Studio()
    defer { model.cleanup() }
    let track = try Audio.convert(fixture(dir,hz:44100,channels:2), into:dir)
    model.songs = [track]
    var data = try Data(contentsOf:track.wav)
    data[data.count / 2] ^= 8
    try data.write(to:track.wav)
    model.review()
    try await settle(model)
    #expect(!model.canBegin)
    #expect(model.checks.contains { $0.id == "音频缓存" && $0.state == .blocked })
    model.begin()
    #expect(!model.running)
}

@Test func textEncodingAndBlockOrder() throws {
    let album = Album(title:"Road", artist:"Band", mode:.ascii)
    let tracks = [TrackInfo(title:"Sun",artist:"Artist"),TrackInfo(title:"Moon")]
    let block = try #require(try album.block(tracks))
    let rows = try #require(block.trackDictionaries() as? [[String:Any]])
    try #require(rows.count == 3)
    #expect(rows[0][DRCDTextTitleKey] as? String == "Road")
    #expect(rows[1][DRCDTextPerformerKey] as? String == "Artist")
    #expect(rows[2][DRCDTextTitleKey] as? String == "Moon")
    #expect(album.problem([TrackInfo(title:"星空")]) != nil)
    let japanese = Album(title:"夜空",artist:"太田貴子",mode:.japanese)
    #expect(try japanese.block([TrackInfo(title:"未来")]) != nil)
    #expect(japanese.problem([TrackInfo(title:"💿")]) != nil)
    #expect(try Album().block(tracks) == nil)
}

@Test func gatedToneAndReversibleGain() throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("tone.wav")
    func tone() throws {
        let file = try AVAudioFile(forWriting:url, settings:Audio.pcm.settings)
        let buf = AVAudioPCMBuffer(pcmFormat: Audio.stereo, frameCapacity: 44100)!
        buf.frameLength = 44100
        for ch in 0...1 {
            for i in 0..<44100 { buf.floatChannelData![ch][i] = Float(sin(2 * Double.pi * 1000 * Double(i) / 44100)) * 0.1 }
        }
        for _ in 0..<5 { try file.write(from:buf) }
    }
    try tone()
    let song = try Audio.convert(url, into:dir)
    let level = try #require(song.meter.loudness)
    #expect(abs(level + 20) < 0.15)
    #expect(Measurement.integrated([0,1e-12]) == nil)
    let car = ListeningMode.car.gains(for:[song])[0]
    let adjusted = try song.adjusted(car, in:dir)
    let actual = try Measurement.scan(adjusted.wav, frames: adjusted.frames)
    #expect(abs((actual.loudness ?? 0) + 16) < 0.1)
    #expect(try adjusted.adjusted(0, in:dir).wav == song.master)
    var high = song
    high.meter.peak = -0.1
    let common = ListeningMode.album.gains(for:[song,high])
    #expect(common[0] == common[1] && common[0] < -0.89)
    #expect(ListeningMode.original.gains(for:[adjusted]) == [0])
}

@Test func readbackDetectsErrorsAndOffset() throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let song = try Audio.convert(fixture(dir,hz:44100,channels:2),into:dir)
    let bytes = try samples(song.wav)
    var disc = bytes + Data(count:44100*4) + bytes
    let plan = Plan(songs:[song,song],gap:1,capacity:360000)
    let full = Readback(plan:plan,mode:.full)
    func read(_ sector: Int, _ count: Int) -> Data { disc.subdata(in: sector*2352..<(sector+count)*2352) }
    #expect(try full.compare(read:read).compared == plan.blocks * 588)
    #expect(try Readback(plan:plan, mode:.sample).compare(read:read).compared == 88200)
    disc[bytes.count+100] = 8
    #expect(throws: Problem.self) { try full.compare(read:read) }
    disc[bytes.count+100] = 0
    let original = disc
    disc = Data(count: 120*4) + original.dropLast(120*4)
    let result = try full.compare(read:read)
    #expect(result.alignment.offset == 120 && result.skipped == 120)
    disc = Data(original.dropFirst(42*4)) + Data(count:42*4)
    #expect(try full.compare(read:read).alignment.offset == -42)
    disc = original
    for i in stride(from:0,to:disc.count,by:2) { disc.swapAt(i,i+1) }
    #expect(try full.compare(read:read).alignment.swapped)
    #expect(throws: Problem.self) { try full.compare(read: { _,_ in Data() }) }
}

@Test @MainActor func previousVersionImportAndReviewInvalidation() async throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let original = try fixture(dir, hz: 44100, channels: 2)
    let list = try JSONDecoder().decode(Playlist.self, from: JSONSerialization.data(withJSONObject: [
        "tracks": [original.path, original.path], "gap": 3, "minutes": 74
    ]))
    let model = Studio()
    defer { model.cleanup() }
    model.add(list.tracks.map { URL(fileURLWithPath: $0) }, replacing: list)
    try await settle(model)
    try #require(model.songs.count == 2)
    #expect(model.album.mode == .off && model.gap == 3 && model.minutes == 74)
    #expect(model.plan.duplicates == [1:0])
    model.review()
    try await settle(model)
    #expect(model.canBegin && model.checks.contains { $0.id == "重复音频" && $0.state == .warning })
    let wav = model.songs[0].wav
    var data = try Data(contentsOf: wav)
    data[data.count / 2] ^= 1
    try data.write(to: wav, options: .atomic)
    model.begin()
    #expect(model.panel == .report && !model.reportOK && model.result == "未开始写入")
}

@Test @MainActor func exportAndReplaceKeepsTrackAndRestoresDraft() async throws {
    let root = try workFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("歌单", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let draft = DraftStore(url: root.appendingPathComponent("recovery.json"))
    let model = Studio(draft: draft)
    defer { model.cleanup() }
    let original = try fixture(root, hz: 96000, channels: 2)
    let before = try Data(contentsOf: original)
    model.add([original,original])
    try await settle(model)
    try #require(model.songs.count == 2)
    model.songs[1].info = TrackInfo(title: "星空", artist: "测试", pause: 4)
    model.apply(.car)
    try await settle(model)
    let first = model.songs[0], second = model.songs[1]
    try #require(second.gain != 0)
    let expected = try samples(second.wav)
    let blocks = model.plan.blocks
    #expect(model.suggestedWAV(for: second).deletingLastPathComponent().path == root.path)
    let json = dir.appendingPathComponent("车载.json")
    try model.savePlaylist(to: json)
    let oldJSON = try Data(contentsOf: json)
    let existing = model.suggestedWAV(for: second)
    #expect(existing.deletingLastPathComponent().path == dir.path)
    try Data("keep".utf8).write(to: existing)
    let dest = model.suggestedWAV(for: second)
    #expect(dest != existing)
    try await model.exportTrack(second, to: dest, replaceTrack: true)
    #expect(model.songs.count == 2 && model.songs[0] == first)
    let updated = model.songs[1]
    #expect(updated.id == second.id && updated.info == second.info && updated.source == dest)
    #expect(updated.original.matchesCD && updated.gain == 0 && updated.mix == nil)
    #expect(model.plan.blocks == blocks)
    #expect(try samples(dest) == expected)
    #expect(try samples(updated.wav) == expected)
    #expect(try Data(contentsOf: existing) == Data("keep".utf8))
    #expect(try Data(contentsOf: original) == before)
    #expect(try Data(contentsOf: json) == oldJSON)
    #expect(try draft.load()?.tracks == [original.path, dest.path])

    let restored = Studio(draft: draft)
    defer { restored.cleanup() }
    restored.restoreDraft()
    try await settle(restored)
    try #require(restored.songs.count == 2)
    #expect(restored.playlistURL == json)
    #expect(restored.songs[1].info == second.info)
    #expect(try samples(restored.songs[1].wav) == expected)
    restored.clear()
    model.remove(1)
    #expect(try samples(dest) == expected)
    #expect(try Data(contentsOf: original) == before)
}

@Test @MainActor func exportCopyAndFailuresPreserveSong() async throws {
    let root = try workFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let model = Studio()
    defer { model.cleanup() }
    let original = try fixture(root, hz:48000, channels:1)
    let track = try Audio.convert(original, into:root)
    model.songs = [track]
    let copy = model.suggestedWAV(for: track)
    try await model.exportTrack(track, to:copy, replaceTrack:false)
    #expect(model.songs == [track] && FileManager.default.fileExists(atPath:copy.path))
    do {
        try await model.exportTrack(track, to:original, replaceTrack:true, replaceExisting:true)
        Issue.record("不能覆盖原曲")
    } catch { #expect(model.songs == [track]) }
    var damaged = try Data(contentsOf:track.wav)
    damaged[damaged.count/2] ^= 1
    try damaged.write(to:track.wav)
    let dest = model.suggestedWAV(for:track)
    do {
        try await model.exportTrack(track, to:dest, replaceTrack:true)
        Issue.record("不应替换损坏的音轨")
    } catch {
        #expect(model.songs == [track])
        #expect(!FileManager.default.fileExists(atPath:dest.path))
    }
}

@Test @MainActor func replacedTrackCannotExportAgain() async throws {
    let root = try workFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let original = try fixture(root, hz:44100, channels:2)
    let draft = DraftStore(url:root.appendingPathComponent("draft.json"))
    let model = Studio(draft:draft)
    defer { model.cleanup() }
    model.add([original,original])
    try await settle(model)
    try #require(model.songs.count == 2)
    let first = model.songs[0]
    let dest = root.appendingPathComponent("first.wav")
    let duplicate = root.appendingPathComponent("duplicate.wav")
    // Failed and copy-only exports do not consume the replacement.
    do {
        try await model.exportTrack(first, to:original, replaceTrack:true)
        Issue.record("应阻止覆盖原文件")
    } catch { #expect(!model.songs[0].exportedAndReplaced) }
    try await model.exportTrack(first, to:root.appendingPathComponent("copy.wav"), replaceTrack:false)
    #expect(!model.songs[0].exportedAndReplaced)
    try await model.exportTrack(first, to:dest, replaceTrack:true)
    #expect(model.songs[0].exportedAndReplaced && !model.songs[1].exportedAndReplaced)
    for replace in [true,false] {
        do {
            try await model.exportTrack(model.songs[0], to:duplicate, replaceTrack:replace)
            Issue.record("已替换的曲目不应再导出")
        } catch { #expect(!FileManager.default.fileExists(atPath:duplicate.path)) }
    }
    try await model.reconvert(model.songs[0])
    model.move(0,to:1)
    model.apply(.car)
    try await settle(model)
    #expect(model.songs[1].exportedAndReplaced && !model.songs[0].exportedAndReplaced)
    let playlist = root.appendingPathComponent("saved.json")
    try model.savePlaylist(to:playlist)
    model.flushDraft()
    let reopened = Studio()
    defer { reopened.cleanup() }
    let list = try JSONDecoder().decode(Playlist.self, from:Data(contentsOf:playlist))
    reopened.add(list.tracks.map { URL(fileURLWithPath:$0) }, replacing:list, playlist:playlist)
    try await settle(reopened)
    #expect(reopened.songs.map(\.exportedAndReplaced) == [false,true])
    let restored = Studio(draft:draft)
    defer { restored.cleanup() }
    restored.restoreDraft()
    try await settle(restored)
    #expect(restored.songs.map(\.exportedAndReplaced) == [false,true])
    try await model.exportTrack(model.songs[0], to:root.appendingPathComponent("other.wav"), replaceTrack:true)
    #expect(model.songs.map(\.exportedAndReplaced) == [true,true])
}

@Test @MainActor func rapidReplacementOnlyWritesOneFile() async throws {
    let root = try workFolder()
    defer { try? FileManager.default.removeItem(at:root) }
    let model = Studio()
    defer { model.cleanup() }
    let track = try Audio.convert(fixture(root,hz:48000,channels:1), into:root)
    model.songs = [track]
    let urls = ["a.wav","b.wav"].map { root.appendingPathComponent($0) }
    let jobs = urls.map { url in Task { try await model.exportTrack(track,to:url,replaceTrack:true) } }
    for job in jobs { _ = await job.result }
    #expect(urls.filter { FileManager.default.fileExists(atPath:$0.path) }.count == 1)
    #expect(model.songs[0].exportedAndReplaced)
}

@Test func capacityGuideBoundaries() throws {
    let capacity = 359847 // 79:57 plus 72 CD sectors
    let limit = capacity - 2 * 4500
    func guide(_ blocks: Int) throws -> CapacityGuide {
        let plan = Plan(songs:[dummy(blocks * 588)], gap:2, capacity:capacity)
        return try #require(CapacityGuide(plan, reserveMinutes:2))
    }
    let line = try guide(limit)
    #expect(line.limitText == "77:57.96")
    #expect(CapacityGuide.clock(capacity) == "79:57.96")
    #expect(line.distanceText == "已到安全线" && line.firstBeyondLine == nil)
    #expect(line.state == .within && line.check.state == .pass)
    #expect(try guide(limit - 1).state == .within)
    let caution = try guide(limit + 1)
    #expect(caution.state == .caution && caution.check.state == .warning)
    #expect(caution.reduceBy == "00:01" && caution.firstBeyondLine == 0)
    let full = try guide(capacity)
    #expect(full.state == .caution && full.firstBeyondDisc == nil)
    let over = try guide(capacity+1)
    #expect(over.state == .over && over.check.state == .blocked)
    #expect(over.firstBeyondDisc == 0)
    #expect(Plan(songs:[dummy(capacity*588+1)],gap:0,capacity:capacity).issue != nil)
    #expect(CapacityGuide(Plan(songs:[],gap:0,capacity:0), reserveMinutes:2) == nil)
}

@Test @MainActor func capacityGuideReactsToEditsAndDeviceChanges() throws {
    let studio = Studio()
    defer { studio.cleanup() }
    studio.songs = [dummy(74*60*44100), dummy(238*44100)]
    #expect(studio.capacityGuide?.limitText == "78:00")
    #expect(studio.capacityGuide?.distanceText == "已到安全线")
    studio.gap = 3
    let guide = try #require(studio.capacityGuide)
    #expect(guide.pauseBlocks == 225 && guide.firstBeyondLine == 1)
    #expect(guide.advice.contains("合计缩短 00:01"))
    #expect(guide.used == studio.plan.blocks && studio.problem == nil)
    studio.songs[1].info.pause = 0
    #expect(studio.capacityGuide?.state == .within)
    studio.songs[1] = dummy(240*44100 + 1)
    studio.gap = 0
    #expect(studio.capacityGuide?.state == .caution)
    studio.reserveMinutes = 1
    #expect(studio.capacityGuide?.state == .within)
    studio.minutes = 74
    #expect(studio.capacityGuide?.limitText == "73:00")
    #expect(studio.capacityGuide?.firstBeyondLine == 0)
    #expect(studio.capacityGuide?.firstBeyondDisc == 1 && studio.problem != nil)
    studio.selectedDrive = "removed"
    #expect(studio.capacityGuide == nil && studio.problem != nil)
    studio.selectedDrive = ""
    #expect(studio.capacityGuide?.state == .over)
}

@Test @MainActor func reservePreferenceAndReview() async throws {
    let suite = "studio.lumaburn.tests." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName:suite))
    defer { prefs.removePersistentDomain(forName:suite) }
    let model = Studio(preferences:prefs)
    defer { model.cleanup() }
    #expect(model.reserveMinutes == 2)
    model.reserveMinutes = 5
    let other = Studio(preferences:prefs)
    defer { other.cleanup() }
    #expect(other.reserveMinutes == 5)
    model.songs = [dummy(76*60*44100)]
    model.review()
    #expect(model.panel == .review)
    #expect(model.checks.contains { $0.id == "安全线" && $0.state == .warning })
    model.leaveReview()
    model.songs = [dummy(80*60*44100 + 1)]
    model.review()
    #expect(model.panel == nil)
}

@Test func loudnessGuidanceUsesCurrentTrackNumbersAndGains() throws {
    var soft = dummy(44100 * 8), loud = dummy(44100 * 9)
    soft.meter.loudness = -26.1
    loud.meter.loudness = -12
    loud.gain = -2
    let unknown = dummy(44100 * 6)
    let tracks = [soft, unknown, loud]
    let levels = try #require(LoudnessRange(tracks))
    #expect(levels.loudest.number == 3 && levels.quietest.number == 1)
    #expect(levels.formatted == "12.1 LU" && levels.needsReview)
    #expect(LoudnessRange([unknown,loud]) == nil)
    #expect(LoudnessRange(tracks,gains:[10,0,-4])?.needsReview == false)
    #expect(LoudnessRange(tracks,gains:[]) == nil)
    soft.meter.loudness = -20
    #expect(LoudnessRange([soft,loud])?.needsReview == true)
    soft.meter.loudness = -19.9
    #expect(LoudnessRange([soft,loud])?.needsReview == false)
}

@Test @MainActor func applyFromReviewAndRecheckWithoutStartingBurn() async throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at:dir) }
    let normal = try fixture(dir, hz:44100, channels:2)
    let quiet = dir.appendingPathComponent("轻声.wav")
    try Audio.applyGain(-12.1, input:normal, output:quiet, frames:44100 * 5)
    let model = Studio()
    defer { model.cleanup() }
    model.add([normal,quiet])
    try await settle(model)
    let original = model.songs
    model.review()
    try await settle(model)
    let check = try #require(model.checks.first { $0.levels != nil })
    #expect(check.state == .warning && check.message.contains("12.1 LU"))
    #expect(check.guidance?.contains("车载均衡") == true)
    #expect(check.levels?.quietest.title == "轻声")
    #expect(model.canBegin && model.panel == .review)
    model.apply(.car, fromReview:true)
    #expect(!model.canBegin)
    model.begin()
    #expect(!model.running)
    model.cancelImport()
    try await settle(model)
    #expect(model.songs == original && model.canBegin)
    #expect(model.checks.contains { $0.levels != nil })
    model.apply(.car, fromReview:true)
    try await settle(model)
    #expect(model.panel == .review && model.canBegin && !model.running)
    #expect(!model.checks.contains { $0.levels != nil })
    #expect(model.reviewFeedback?.contains("12.1 LU") == true)
    #expect(model.songs.map(\.id) == original.map(\.id))
    #expect(model.songs.map(\.source) == original.map(\.source))
    #expect(model.checks.contains { $0.id == "音频缓存" && $0.state == .pass })
    model.begin()
    #expect(model.running && model.simulated)
    model.cancel()
}

@Test func readRetryBudgetAndDiagnostics() throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let song = try Audio.convert(fixture(dir,hz:44100,channels:2),into:dir)
    let bytes = try samples(song.wav)
    let full = Readback(plan: Plan(songs: [song], gap: 0, capacity: 375), mode: .full)
    var attempts = 0
    let corrected = try full.compare { sector, count in
        var data = bytes.subdata(in: sector*2352..<(sector+count)*2352)
        if sector == 0 {
            attempts += 1
            if attempts == 1 { throw Problem("暂时不可读") }
            if attempts == 2 { return Data() }
            if attempts == 3 { data[0] ^= 1 }
        }
        return data
    }
    #expect(attempts == 4 && corrected.retries == 3)
    #expect(corrected.summary.contains("100%"))
    attempts = 0
    do {
        _ = try full.compare { sector, count in
            var data = bytes.subdata(in: sector*2352..<(sector+count)*2352)
            if sector == 0 { attempts += 1; data[0] ^= 1 }
            return data
        }
        Issue.record("持续差异不能通过")
    } catch let issue as Problem {
        #expect(issue.cause == .mismatch && attempts == 4)
        #expect(issue.message.contains("第 1 轨") && issue.message.contains("00:00.00"))
    }
    attempts = 0
    do {
        _ = try full.compare { _,_ in attempts += 1; throw Problem("设备断开") }
        Issue.record("读取失败不能通过")
    } catch let issue as Problem { #expect(issue.cause == .unreadable && attempts == 4) }
    attempts = 0
    #expect(throws: CancellationError.self) {
        try full.compare { _,_ in attempts += 1; throw CancellationError() }
    }
    #expect(attempts == 1)
}

@Test @MainActor func historyRoundTripAndReferenceRebuild() async throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = HistoryStore(url: dir.appendingPathComponent("History.json"))
    let model = Studio(historyStore: store)
    defer { model.cleanup() }
    let url = try fixture(dir,hz:44100,channels:2)
    model.add([url,url])
    try await settle(model)
    model.apply(.car)
    try await settle(model)
    model.songs[1].info.pause = 3
    model.album.title = "夜曲"
    let ref = DiscReference(model.plan, playlist: model.snapshot)
    #expect(ref.starts == [0,600] && ref.blocks == 975)
    #expect(ref.rendered != model.snapshot.fingerprints)
    let rebuilt = try ref.prepare(in: dir, current: [])
    #expect(rebuilt.blocks == 975 && rebuilt.songs[0].mixDigest == ref.rendered[0])
    model.review()
    try await settle(model)
    model.begin()
    model.cancel()
    let saved = try #require(try store.load().first)
    #expect(saved.kind == .demo && !saved.sealed && saved.reference == ref)
    #expect(saved.report.contains("夜曲") && !saved.report.contains(dir.path))
    let other = Studio(historyStore: store)
    defer { other.cleanup() }
    other.showHistory()
    #expect(other.referenceID == saved.id && other.historyReference == ref)
    other.restoreSelected()
    try await settle(other)
    #expect(other.simulated && other.snapshot == ref.playlist && other.panel == nil)
    other.showHistory()
    other.referenceID = saved.id
    other.deleteSelected()
    #expect(try store.load().isEmpty && FileManager.default.fileExists(atPath: url.path))
    try FileManager.default.removeItem(at: url)
    #expect(throws: Problem.self) { try ref.prepare(in: dir, current: []) }
    #expect(try ref.prepare(in: dir, current: model.songs).blocks == 975)
}

@MainActor private func waitForReport(_ studio: Studio) async throws {
    for _ in 0..<200 where studio.running { try await Task.sleep(for: .milliseconds(20)) }
    try #require(studio.panel == .report)
}

@Test @MainActor func independentVerificationAndCancellation() async throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = HistoryStore(url: dir.appendingPathComponent("verify.json"))
    let model = Studio(historyStore: store)
    defer { model.cleanup() }
    let url = try fixture(dir,hz:44100,channels:2)
    model.add([url])
    try await settle(model)
    let ref = DiscReference(model.plan, playlist: model.snapshot)
    let bytes = try samples(model.songs[0].wav)
    let source = VerificationSource(table: { ref in
        Disc.match([0], modes: [0], end: 375, expected: ref.starts, blocks: ref.blocks)
    }, medium: { .init(id: 44, node: "memory") }, compare: { _, plan, mode, update in
        try Readback(plan: plan, mode: mode).compare(read: { start, count in
            bytes.subdata(in: start*2352..<(start+count)*2352)
        }, update: update)
    })
    model.clear()
    model.showHistory()
    model.verifyReference(ref, source: source, name: "内存", medium: "CD-R")
    try await waitForReport(model)
    #expect(model.reportOK && model.result == "完整回读通过" && model.details.contains("100%"))
    #expect(model.songs.isEmpty && model.simulated && model.history.first?.kind == .check)
    model.showHistory(recheck: true)
    #expect(model.historyReference == ref)
    model.verifyReference(ref, source: source, name: "内存", medium: "CD-R")
    model.cancel()
    try await waitForReport(model)
    #expect(!model.reportOK && model.result == "已停止验证")
    var generation: UInt64 = 42
    let changed = VerificationSource(table: source.table, medium: {
        generation += 1
        return .init(id: generation, node: "memory")
    }, compare: { _,_,_,_ in Issue.record("换盘后不应读取"); throw Problem("异常") })
    model.showHistory()
    model.verifyReference(ref, source: changed, name: "内存", medium: "CD-R")
    try await waitForReport(model)
    #expect(!model.reportOK && model.details.contains("盘片已变化"))
    try FileManager.default.removeItem(at: url)
    model.showHistory()
    model.readMode = .toc
    model.verifyReference(ref, source: source, name: "内存", medium: "CD-R")
    try await waitForReport(model)
    #expect(model.reportOK && model.details.contains("音频未回读"))
    model.showHistory()
    model.readMode = .full
    model.verifyReference(ref, source: source, name: "内存", medium: "CD-R")
    try await waitForReport(model)
    #expect(!model.reportOK && model.details.contains("恢复原文件"))
    #expect(try store.load().count == 5)
}

@Test @MainActor func protectionThresholdsAndMediaChange() {
    #expect(Safety.powerWarning(percent: 20, onBattery: true) != nil)
    #expect(Safety.powerWarning(percent: 21, onBattery: true) == nil)
    #expect(Safety.powerWarning(percent: 5, onBattery: false) == nil)
    var clock = JobClock()
    clock.reset(at: 0)
    clock.tick(at: 30, phase: "写入", fraction: 0.5, writing: true)
    #expect(clock.estimate == "00:30")
    clock.tick(at: 120, phase: "写入", fraction: 0.5, writing: true)
    #expect(clock.warning != nil && clock.estimate == nil)
    clock.tick(at: 121, phase: "正在封盘", fraction: 0.5, writing: false)
    #expect(clock.warning == nil && clock.estimate == nil)
    let model = Studio()
    defer { model.cleanup() }
    model.selectedDrive = "A"
    model.panel = .review
    model.mediaChanged("B")
    #expect(model.panel == .review)
    model.mediaChanged("A")
    #expect(model.panel == nil && model.notice != nil)
}

@Test @MainActor func corruptedHistoryIsPreserved() throws {
    let dir = try workFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("history.json")
    let original = Data("broken".utf8)
    try original.write(to: url)
    let model = Studio(historyStore: HistoryStore(url: url))
    defer { model.cleanup() }
    #expect(model.historyWarning != nil && model.history.isEmpty)
    #expect(try Data(contentsOf: url) == original)
}

private func lockedDisc(valid: Bool = true, present: Bool = true, changing: Bool = false,
                        blank: Bool = true, cdR: Bool = true, capacity: Int = 359847,
                        id: UInt64? = nil, rates: [Double]? = nil) -> LockedMedia {
    LockedMedia(valid: valid, present: present, transitioning: changing, blank: blank,
                cdR: cdR, capacity: capacity, mediaID: id, speeds: rates)
}

@Test func exclusiveAccessMayHideMountedNode() throws {
    let rate = 4 * CDRate.one
    let supported = [rate, 10 * CDRate.one]
    for snapshot in [lockedDisc(id: 33, rates: supported), lockedDisc(rates: supported), lockedDisc()] {
        try snapshot.validate(expectedID: 33, expectedCapacity: 359847, confirmedRates: supported, speed: rate)
    }
    try lockedDisc(rates: []).validate(expectedID: nil, expectedCapacity: 359847, confirmedRates: [], speed: 0)
}

@Test func exclusiveAccessMustRejectChangedMediaAndUnsupportedRates() throws {
    let rate = 4 * CDRate.one
    let invalid: [(LockedMedia, String)] = [
        (lockedDisc(valid: false), "断开"), (lockedDisc(present: false), "未检测到"),
        (lockedDisc(changing: true), "重新识别"), (lockedDisc(blank: false), "空白盘"),
        (lockedDisc(cdR: false), "类型"), (lockedDisc(capacity: 0), "容量"),
        (lockedDisc(capacity: 359848), "容量"), (lockedDisc(id: 99), "标识"),
        (lockedDisc(rates: []), "写速"), (lockedDisc(rates: [10 * CDRate.one]), "写速")
    ]
    for (media, hint) in invalid {
        do {
            try media.validate(expectedID: 33, expectedCapacity: 359847, confirmedRates: [rate], speed: rate)
            Issue.record("未拦截异常：\(hint)")
        } catch let error as Problem {
            #expect(error.message.contains(hint))
        }
    }
    #expect(throws: Problem.self) {
        try lockedDisc().validate(expectedID: nil, expectedCapacity: 359847, confirmedRates: [], speed: rate)
    }
}

@Test @MainActor func recorderProbeCannotStartSimulationOrWriteWithoutReview() {
    let model = Studio()
    defer { model.cleanup() }
    model.testRecorder()
    #expect(model.panel == nil && model.history.isEmpty && !model.running)
    model.panel = .review
    model.testRecorder()
    #expect(model.panel == .review && model.record == nil && !model.running)
    model.selectedDrive = "missing"
    model.testRecorder()
    #expect(model.panel == .review && model.record == nil && !model.running)
}

private func sandboxFolder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

@Test func filesToISOAndReimport() throws {
    let dir = try sandboxFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = dir.appendingPathComponent("hello.txt")
    try Data("data test".utf8).write(to: source)
    let iso = try MediaBuilder.prepare(kind: .data, inputs: [source], folder: dir.appendingPathComponent("build"), title: "TEST")
    try iso.check()
    let copy = try MediaBuilder.prepare(kind: .image, inputs: [iso.file], folder: dir.appendingPathComponent("copy"), title: "")
    #expect(iso.digest == copy.digest)
    try Data([0]).write(to: copy.file)
    #expect(throws: Error.self) { try copy.check() }
    #expect(throws: Error.self) { try PreparedImage(source, kind: .image) }
    #expect(throws: Error.self) { try MediaBuilder.prepare(kind: .data, inputs: [source,source], folder: dir.appendingPathComponent("dup"), title: "") }
}

@Test func extractAndEncode() throws {
    let dir = try sandboxFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sample = try fixture(dir, hz: 44100, channels: 2)
    let tracks = try MediaBuilder.rip([sample], into: dir, update: { _ in })
    #expect(tracks.count == 1)
    #expect(throws: Error.self) { try MediaBuilder.rip([sample], into: dir, update: { _ in }) }
    guard MediaBuilder.tool("ffmpeg") != nil else { return }
    let image = try MediaBuilder.prepare(kind: .mp3, inputs: tracks, folder: dir.appendingPathComponent("mp3"), title: "CAR")
    try image.check()
}

@Test func videoDVDLayout() throws {
    guard ["ffmpeg","dvdauthor","mkisofs"].allSatisfy({ MediaBuilder.tool($0) != nil }) else { return }
    let dir = try sandboxFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let movie = dir.appendingPathComponent("demo.mpg")
    let raw = dir.appendingPathComponent("sample.raw")
    try Data(repeating: 100, count: 320 * 240 * 3 / 2 * 75).write(to: raw)
    let wav = try fixture(dir, hz: 44100, channels: 2)
    try MediaBuilder.run("ffmpeg",["-v","error","-f","rawvideo","-s","320x240","-pix_fmt","yuv420p","-i",raw.path,"-i",wav.path,"-t","3","-target","pal-dvd",movie.path],in: dir)
    let image = try MediaBuilder.prepare(kind: .video, inputs: [movie], folder: dir.appendingPathComponent("dvd"), title: "MOVIE")
    try image.check()
}

@Test func discSetPackingAndResetGaps() throws {
    let songs = [3090,1860,690].map { dummy($0*44100) }
    let plan = Plan(songs:songs,gap:2,capacity:4798*75)
    for style in SplitStyle.allCases {
        let list = try plan.volumes(style:style,reserve:2)
        #expect(list == [0..<1,1..<3])
        for r in list {
            let p = Plan(songs:Array(songs[r]),gap:2,capacity:plan.capacity-9000)
            #expect(p.issue == nil)
        }
    }
    let full = Plan(songs:(0..<101).map { _ in dummy(4*44100) },gap:0,capacity:360000)
    #expect(try full.volumes(style:.order,reserve:0).map(\.count) == [99,2])
    #expect(try full.volumes(style:.balanced,reserve:0).map(\.count) == [51,50])
    #expect(throws: Error.self) { try Plan(songs:songs,gap:0,capacity:10000).volumes(style:.artist,reserve:1) }
}

@Test @MainActor func splitKeepsPlaylistAndBuildsCorrectDisc() throws {
    let studio = Studio()
    defer { studio.cleanup() }
    studio.songs = [3090,1860,690].map { dummy($0*44100) }
    studio.discs = try studio.plan.volumes(style:.balanced,reserve:2)
    #expect(studio.hasNext)
    #expect(studio.snapshot.tracks.count == 3)
    #expect(studio.activeList.tracks.count == 1)
    studio.discIndex = 1
    #expect(studio.activeList.tracks.count == 2)
    #expect(studio.plan.blocks == 2552*75)
    #expect(studio.historyReference?.starts == [0,1862*75])
    studio.gap = 0
    #expect(studio.discs.isEmpty)
    #expect(studio.plan.songs.count == 3)
}

@Test @MainActor func waveEditsRebuild() throws {
    let dir = try sandboxFolder()
    defer { try? FileManager.default.removeItem(at:dir) }
    let sample = try fixture(dir,hz:44100,channels:2)
    var source = try Audio.convert(sample,into:dir)
    #expect(source.meter.waveform.count == 50)
    source.fades = Fades(start:1,end:2)
    let result = try source.adjusted(0,in:dir)
    #expect(result.mixDigest != nil && result.mixDigest != source.meter.digest)
    let studio = Studio()
    defer { studio.cleanup() }
    studio.songs = [result]
    let ref = try #require(studio.historyReference)
    let recovered = try ref.prepare(in:dir,current:[])
    #expect(recovered.songs.first?.mixDigest == result.mixDigest)
    #expect(try Measurement.scan(source.master,frames:source.frames).digest == source.meter.digest)
    var list = studio.snapshot
    list.fades = [Fades(start:48,end:0)]
    #expect(throws: Error.self) { try list.validate() }
}

@Test func mediaChecksBeforeWriteAndErase() throws {
    func drive(_ type: String, blank: Bool = true, id: UInt64? = 1) -> OpticalTarget {
        OpticalTarget(id:"unit",name:"Fixture",firmware:"1",type:type,mediaID:id,blank:blank,
                      writable:true,erasable:true,busy:false,free:200,rates:[705])
    }
    let cd = drive(DRDeviceMediaTypeCDR)
    #expect(cd.issue(kind:.video,blocks:1,rate:0) != nil)
    #expect(cd.issue(kind:.data,blocks:200,rate:705) == nil)
    #expect(cd.issue(kind:.data,blocks:201,rate:0) != nil)
    #expect(cd.issue(kind:.image,blocks:2,rate:706) != nil)
    #expect(drive(DRDeviceMediaTypeBDR).issue(kind:.data,blocks:100,rate:0) == nil)
    #expect(drive(DRDeviceMediaTypeDVDR).issue(kind:.video,blocks:100,rate:0) == nil)
    #expect(drive(DRDeviceMediaTypeCDR,blank:false).issue(kind:.erase,blocks:0,rate:0) != nil)
    #expect(drive(DRDeviceMediaTypeCDRW,blank:false).issue(kind:.erase,blocks:0,rate:0) == nil)
    #expect(drive(DRDeviceMediaTypeCDRW,blank:false,id:nil).issue(kind:.erase,blocks:0,rate:0) != nil)
    #expect(drive(DRDeviceMediaTypeCDRW,blank:false).issue(kind:.data,blocks:10,rate:0) != nil)
}

@Test func trackSectorOffsetsAndVerification() throws {
    let dir = try sandboxFolder()
    defer { try? FileManager.default.removeItem(at:dir) }
    let source = dir.appendingPathComponent("test.iso")
    var data = Data(repeating:0,count:80*2048)
    data.replaceSubrange(32769..<32774,with:"CD001".utf8)
    try data.write(to:source)
    let image = try PreparedImage(source,kind:.image)
    let producer = try ImageProducer(image)
    for cd in [true,false] {
        let track = try producer.track(cd:cd)
        #expect((track.properties()[DRTrackModeKey] as? NSNumber)?.intValue == (cd ? 4 : 5))
        #expect(track.properties()[DRVerificationTypeKey] as? String == DRVerificationTypeProduceAgain)
        #expect(track.length().sectors() == 80)
        #expect(track.testProductionSpeed(forLength:65536) > 0)
        var buf = [CChar](repeating:0,count:4096)
        #expect(producer.produce(track,into:&buf,length:4096,address:16,blockSize:2048,flags:nil) == 4096)
        #expect(buf[1] == 67)
        #expect(producer.produce(track,into:&buf,length:4096,address:79,blockSize:2048,flags:nil) == 2048)
        #expect(producer.produce(track,into:&buf,length:4096,address:80,blockSize:2048,flags:nil) == 0)
        #expect(producer.responds(to:NSSelectorFromString("produceDataForTrack:intoBuffer:length:atAddress:blockSize:ioFlags:")))
    }
}

@Test func restoreDiscRangesAndRejectCorruption() throws {
    var list = Playlist(tracks:["/a","/b","/c"],gap:2,minutes:80,discEnds:[1,3],selectedDisc:1)
    try list.validate()
    #expect(list.ranges == [0..<1,1..<3])
    for ends in [[3,2],[0,3],[1,2],[1,4],[-1,3],[Int.max,3]] {
        list.discEnds = ends
        #expect(throws:Error.self) { try list.validate() }
    }
}

@Test @MainActor func eraseNeedsExplicitConfirmation() {
    let model = Workbench()
    model.kind = .erase
    let target = OpticalTarget(id:"test",name:"test",firmware:"1",type:DRDeviceMediaTypeCDRW,
                               mediaID:1,blank:false,writable:true,erasable:true,busy:false,free:0,rates:[])
    model.targets = [target]
    model.device = target.id
    model.confirmed = target
    model.begin(eraseConfirmation:"")
    #expect(!model.busy)
    model.mediaChanged(target.id)
    #expect(model.confirmed == nil)
}

@Test @MainActor func coverAndPagination() throws {
    let song = dummy(352800)
    let pdf = try CoverPDF.make(album:Album(title:"Winter"),volumes:[Array(repeating:song,count:21),[song]],style:.ocean,photo:nil)
    let doc = try #require(PDFDocument(data:pdf))
    #expect(doc.pageCount == 3)
    #expect(doc.page(at:0)?.string?.contains("Winter") == true)
    #expect(doc.page(at:2)?.string?.contains("DISC 02") == true)
}
