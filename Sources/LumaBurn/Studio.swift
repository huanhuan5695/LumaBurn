import SwiftUI
import AVFoundation
import DiscRecording
import UniformTypeIdentifiers

enum Panel: String, Identifiable {
    case review, progress, report, history
    var id: String { rawValue }
}

@Observable @MainActor final class Studio {
    var album = Album() { didSet { scheduleSave() } }
    var songs: [Song] = [] {
        didSet {
            if !discs.isEmpty && (songs.map(\.id) != oldValue.map(\.id) || songs.map(\.frames) != oldValue.map(\.frames) || songs.map(\.info.pause) != oldValue.map(\.info.pause)) { discs = [] }
            scheduleSave()
        }
    }
    var discs = [Range<Int>]() { didSet { scheduleSave() } }
    var discIndex = 0 { didSet { stop(); scheduleSave() } }
    var discRange: Range<Int> { discs.indices.contains(discIndex) ? discs[discIndex] : songs.indices }
    var discTitle: String { discs.isEmpty ? "" : "DISC \(discIndex+1) / \(discs.count)" }
    var hasNext: Bool { discs.indices.contains(discIndex+1) }
    var lastSpeed: Double? {
        guard let drive, let value = preferences?.double(forKey: "verifiedSpeed:" + drive.name),
              value > 0, rateOptions.contains(value) else { return nil }
        return value
    }
    var gap = 2 { didSet { if transition { stop() }; if gap != oldValue { discs = [] }; scheduleSave() } }
    var minutes = 80 { didSet { scheduleSave() } }
    var speed = 0.0
    var rateOptions: [Double] { simulated ? CDRate.demo : (drive?.speeds ?? []) }
    var requestedRate: String { CDRate.label(speed) }
    var estimatedTime: String? { CDRate.estimate(blocks: plan.blocks, rate: speed) }
    var liveRate: Double?
    var peakRate: Double?
    private(set) var jobRate = 0.0
    var rateSummary: String {
        let target = CDRate.label(jobRate)
        if simulated { return "模拟写速  \(target) · 无实测数据" }
        return "请求写速  \(target)\n峰值写速  " + (peakRate.map(CDRate.label) ?? "未报告")
    }
    var drives: [Drive] = []
    var selectedDrive = "" { didSet { speed = 0 } }
    var drive: Drive? { drives.first { $0.id == selectedDrive } }
    var simulated: Bool { selectedDrive.isEmpty }
    var audioCapacity: Int? {
        if simulated { return minutes * 4500 }
        guard let drive, let disc = drive.disc, disc.kind == "CD-R", disc.blank, drive.capacity > 0 else { return nil }
        return drive.capacity
    }
    var plan: Plan { Plan(songs: Array(songs[discRange]), gap: gap, capacity: audioCapacity ?? 0) }
    var reserveMinutes = CapacityGuide.defaultMinutes {
        didSet { preferences?.set(reserveMinutes, forKey: CapacityGuide.preferenceKey) }
    }
    var capacityGuide: CapacityGuide? { CapacityGuide(plan, reserveMinutes: reserveMinutes) }
    var displayedDrive: Drive? {
        simulated ? (drives.first { $0.disc != nil } ?? drives.first) : drive
    }
    var problem: String? {
        if !simulated && drive == nil { return "刻录机已断开，请重新连接" }
        return drive?.problem ?? plan.issue
    }
    var loading = ""
    var notice: String?
    var panel: Panel?
    var busy: Bool { !loading.isEmpty || panel != nil }
    var phase = ""
    var progress = 0.0
    var result = ""
    var details = ""
    var reportOK = false
    var abortRequested = false
    var running: Bool { panel == .progress }
    var playingID: UUID?
    var isPlaying = false
    var elapsed = 0.0
    var duration = 0.0
    var verifyMode = VerifyMode.toc
    @ObservationIgnored private var readTask: Task<Void, Never>?
    private let historyStore: HistoryStore?
    private var historyReadable = true
    private(set) var history = [JobRecord]()
    private(set) var historyWarning: String?
    private(set) var record: JobRecord?
    var referenceID: UUID?
    var readerID = "" { didSet { readerWarning = nil } }
    var readerWarning: String?
    var readMode = VerifyMode.full
    var clock = JobClock()
    var powerAlert: String?
    private var lastBatteryCheck = 0.0
    var demoRunning: Bool { record?.kind == .demo }
    var historyReference: DiscReference? {
        if let referenceID { return history.first { $0.id == referenceID }?.reference }
        guard !songs.isEmpty else { return nil }
        return DiscReference(plan, playlist: activeList)
    }
    var reader: Drive? { drives.first { $0.id == readerID } }
    var validationIssue: String? {
        guard let reference = historyReference else { return "请选择历史记录，或先在主界面添加歌曲。" }
        do { try reference.validate() } catch { return error.localizedDescription }
        guard let reader else { return "请连接并选择用于验盘的光驱。" }
        guard let disc = reader.disc, disc.isCD, !disc.blank else { return "请放入已刻录的音乐 CD，等待光驱识别。" }
        return nil
    }
    var verifying = false
    var transitionGap = 0
    var transition = false
    var current: Song? { songs.first { $0.id == playingID } }
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var importTask: Task<Void,Never>?
    @ObservationIgnored private var exportingTracks = Set<UUID>()
    @ObservationIgnored private var write: WriteSession?
    @ObservationIgnored private var confirmedDrive: Drive?
    @ObservationIgnored private var timer: Timer?
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LumaBurn-" + UUID().uuidString)

    private let preferences: UserDefaults?
    private let draft: DraftStore?
    private(set) var playlistURL: URL?
    var savedDraft: Playlist?
    var draftStatus = ""
    @ObservationIgnored private var saveTask: Task<Void,Never>?
    @ObservationIgnored private var inspection: Task<Void,Never>?
    private var reviewedFiles = [CacheStamp]()
    private var reviewedList: Playlist?
    private var reviewedTracks = [UUID]()
    var checks = [Check]()
    var checking = false
    var reviewFeedback: String?
    var canBegin: Bool { loading.isEmpty && !checking && !checks.isEmpty && !checks.contains { $0.state == .blocked } && problem == nil }
    var snapshot: Playlist {
        var result = playlist(for:songs)
        if discs.indices.contains(discIndex) {
            result.discEnds = discs.map(\.upperBound)
            result.selectedDisc = discIndex
        }
        return result
    }
    var activeList: Playlist { playlist(for: plan.songs) }
    private func playlist(for songs: [Song]) -> Playlist {
        Playlist(tracks: songs.map(\.source.path), gap: gap, minutes: minutes, info: songs.map(\.info),
                 fades: songs.contains { $0.fades.active } ? songs.map(\.fades) : nil,
                 gains: songs.map(\.gain), album: album, fingerprints: songs.map(\.meter.digest),
                 exportedAndReplaced: songs.map(\.exportedAndReplaced))
    }
    init(draft: DraftStore? = nil, preferences: UserDefaults? = nil, historyStore: HistoryStore? = nil) {
        self.historyStore = historyStore
        do { history = try historyStore?.load() ?? [] }
        catch {
            historyReadable = false
            historyWarning = "历史文件无法读取，原文件已保留。本次新增记录仅在退出前可用。"
        }
        self.preferences = preferences
        if let saved = preferences?.integer(forKey: CapacityGuide.preferenceKey), CapacityGuide.options.contains(saved) {
            reserveMinutes = saved
        }
        self.draft = draft
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { notice = "无法建立音频缓存：\(error.localizedDescription)" }
        do { savedDraft = try draft?.load() }
        catch { notice = "无法读取上次草稿，原文件仍保留。\n" + error.localizedDescription }
        refresh()
    }

    private func scheduleSave() {
        guard draft != nil, savedDraft == nil else { return }
        saveTask?.cancel()
        draftStatus = "正在保存草稿…"
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.flushDraft()
        }
    }
    func flushDraft() {
        guard let draft, saveTask != nil, savedDraft == nil else { return }
        saveTask?.cancel()
        saveTask = nil
        do {
            var recovery = snapshot
            recovery.savedPlaylistPath = playlistURL?.path
            try draft.store(recovery)
            draftStatus = songs.isEmpty ? "" : "草稿已保存"
        } catch { draftStatus = "草稿保存失败，请按 ⌘S" }
    }

    func restoreDraft() {
        guard let savedDraft, songs.isEmpty, !busy else { return }
        let saved = savedDraft.savedPlaylistPath.map { URL(fileURLWithPath: $0) }
        add(savedDraft.tracks.map { URL(fileURLWithPath: $0) }, replacing: savedDraft, playlist: saved)
    }

    func cleanup() {
        flushDraft()
        inspection?.cancel()
        readTask?.cancel()
        importTask?.cancel()
        player?.stop()
        timer?.invalidate()
        try? FileManager.default.removeItem(at: directory)
    }

    func mediaChanged(_ id: String) {
        guard !simulated, selectedDrive == id, panel == .review else { return }
        leaveReview()
        notice = "设备或盘片已变化，请重新体检并确认写入。"
    }

    func refresh() {
        guard !running else { return }
        let next = Drive.devices().map(Drive.init).filter { !$0.id.isEmpty }
        if next != drives { drives = next }
        if panel != .report && panel != .history && speed != 0 && !rateOptions.contains(speed) {
            speed = 0
            notice = "原写速已不可用，已恢复自动。请重新检查刻录速度。"
        }
        if panel == .review && !simulated && (drive == nil || drive != confirmedDrive) {
            leaveReview()
            notice = "设备或盘片已变化，请重新确认。"
        }
    }

    func pick() {
        let chooser = NSOpenPanel()
        chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = true
        chooser.allowedContentTypes = [.audio, .folder]
        chooser.prompt = "添加音乐"
        if chooser.runModal() == .OK { add(chooser.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) }
    }

    func demo() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: "Samples") ?? []
        add(urls.sorted { $0.path < $1.path })
    }

    func add(_ urls: [URL], replacing: Playlist? = nil, playlist: URL? = nil) {
        guard !busy else { return }
        if let replacing {
            do { try replacing.validate(); guard replacing.tracks.count == urls.count else { throw Problem("歌单曲数不符") } } catch { notice = error.localizedDescription; return }
        }
        loading = "正在读取音乐…"
        let folder = directory
        importTask = Task {
            defer { loading = ""; importTask = nil }
            var prepared = [Song](), failures = [String]()
            do {
                let scan = Task.detached { try replacing == nil ? Audio.expand(urls) : urls }
                let files = try await withTaskCancellationHandler(operation: { try await scan.value }, onCancel: { scan.cancel() })
                for (index, url) in files.enumerated() {
                    try Task.checkCancellation()
                    loading = "准备 \(index + 1)/\(files.count) · \(url.lastPathComponent)"
                    let job = Task.detached {
                        var song = try Audio.convert(url, into: folder)
                        do {
                            if let expected = replacing?.fingerprints?[index], expected != song.meter.digest {
                                throw Problem("源文件的音频已改变，请重新导入")
                            }
                            if let info = replacing?.info?[index] { song.info = info }
                            else { song.info = await TrackInfo.from(url) }
                            song.fades = replacing?.fades?[index] ?? Fades()
                            song.exportedAndReplaced = replacing?.exportedAndReplaced?[index] ?? false
                            return try song.adjusted(replacing?.gains?[index] ?? 0, in: folder)
                        } catch { song.discard(); throw error }
                    }
                    do {
                        let song = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
                        prepared.append(song)
                    } catch { failures.append("\(url.lastPathComponent) · \(error.localizedDescription)") }
                }
                try Task.checkCancellation()
                if let replacing, !prepared.isEmpty {
                    guard failures.isEmpty else { throw Problem("歌单未替换，请检查原文件。\n" + failures.prefix(6).joined(separator: "\n")) }
                    clear()
                    playlistURL = playlist
                    album = replacing.album ?? Album()
                    gap = (0...5).contains(replacing.gap) ? replacing.gap : 2
                    minutes = replacing.minutes == 74 ? 74 : 80
                }
                if !prepared.isEmpty {
                    savedDraft = nil
                    songs += prepared
                    if let replacing {
                        discs = replacing.ranges
                        discIndex = replacing.selectedDisc ?? 0
                    }
                }
                if !failures.isEmpty { notice = "未能导入 \(failures.count) 首\n" + failures.prefix(6).joined(separator: "\n") }
            } catch {
                prepared.forEach { $0.discard() }
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
    }

    func cancelImport() { importTask?.cancel() }

    func suggestedWAV(for song: Song) -> URL {
        let fm = FileManager.default
        let folders = [playlistURL?.deletingLastPathComponent(), song.source.deletingLastPathComponent()]
        let folder = folders.compactMap { $0 }.first {
            !$0.path.hasPrefix(Bundle.main.bundlePath + "/") && fm.isWritableFile(atPath: $0.path)
        } ?? fm.urls(for: .musicDirectory, in: .userDomainMask)[0]
        let base = song.name.trimmingCharacters(in: .whitespacesAndNewlines) + " (CD)"
        var candidate = folder.appendingPathComponent(base + ".wav")
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n).wav")
            n += 1
        }
        return candidate
    }

    func exportTrack(_ song: Song, to url: URL, replaceTrack: Bool, replaceExisting: Bool = false) async throws {
        guard !busy, songs.contains(song) else { throw Problem("当前曲目不可用") }
        guard exportingTracks.insert(song.id).inserted else { throw Problem("这首歌正在导出，请稍等。") }
        defer { exportingTracks.remove(song.id) }
        let protected = songs.flatMap { [$0.source, $0.master, $0.wav] }
        let job = Task.detached {
            try Audio.exportWAV(song, to: url, protecting: protected, replaceExisting: replaceExisting)
        }
        let measured = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
        guard replaceTrack else { return }
        guard !busy, !Task.isCancelled, let index = songs.firstIndex(of: song) else {
            throw Problem("WAV 已保存，但歌单已变化，未替换曲目。")
        }
        // The export includes the applied gain. Promote the exact rendered cache
        // to master so previews, drafts and future exports never apply it twice.
        let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let updated = Song(id: song.id, source: url, master: song.wav, meter: measured,
                           info: song.info, exportedAndReplaced: true, frames: song.frames, clipped: song.clipped,
                           sourceBytes: bytes.map(Int64.init), original: SourceFormat(Audio.pcm, extension: "wav"))
        if playingID == song.id || transition { stop() }
        songs[index] = updated
        if song.mix != nil { try? FileManager.default.removeItem(at: song.master) }
        flushDraft()
    }

    func reconvert(_ song: Song) async throws {
        guard !busy, songs.contains(song) else { throw Problem("当前曲目不可用") }
        let folder = directory
        let job = Task.detached {
            var next = try Audio.convert(song.source, into: folder)
            next.info = song.info
            next.fades = song.fades
            next.exportedAndReplaced = song.exportedAndReplaced
            do { return try next.adjusted(song.gain, in: folder) }
            catch { next.discard(); throw error }
        }
        var updated = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
        guard !Task.isCancelled, !busy, let index = songs.firstIndex(of: song) else {
            updated.discard()
            throw Problem("歌单已变动，已保留原来的音轨。")
        }
        if playingID == song.id || transition { stop() }
        updated.id = song.id
        songs[index] = updated
        song.discard()
    }

    func edit(_ next: Album, tracks: [TrackInfo]) {
        guard !busy, tracks.count == songs.count else { return }
        if transition { stop() }
        album = next
        for i in songs.indices { songs[i].info = tracks[i] }
    }

    func apply(_ mode: ListeningMode, fromReview: Bool = false) {
        guard !songs.isEmpty else { return }
        if fromReview {
            guard panel == .review, canBegin, checks.contains(where: { $0.levels != nil }) else { return }
            reviewFeedback = nil
        } else if busy { return }
        stop()
        let originals = songs, gains = mode.gains(for: songs), folder = directory
        loading = "正在准备响度调整…"
        importTask = Task {
            defer {
                loading = ""
                importTask = nil
                if fromReview && panel == .review {
                    refresh()
                    if panel == .review { runChecks() }
                }
            }
            var prepared = [Song]()
            do {
                for (i, song) in originals.enumerated() {
                    try Task.checkCancellation()
                    loading = "调整响度 \(i+1)/\(originals.count) · \(song.name)"
                    let job = Task.detached { try song.adjusted(gains[i], in: folder) }
                    let updated = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
                    prepared.append(updated)
                }
                try Task.checkCancellation()
                songs = prepared
                if fromReview, let before = LoudnessRange(originals), let after = LoudnessRange(prepared) {
                    reviewFeedback = "已应用「\(mode.rawValue)」 · 响度差 \(before.formatted) → \(after.formatted)"
                }
                for url in originals.compactMap(\.mix) { try? FileManager.default.removeItem(at: url) }
            } catch {
                for url in prepared.compactMap(\.mix) { try? FileManager.default.removeItem(at: url) }
                if fromReview {
                    reviewFeedback = Task.isCancelled ? "已取消调整，保留原来的音轨。" : "调整失败，已保留原音轨。\(error.localizedDescription)"
                } else if !Task.isCancelled { notice = "响度调整未应用。\n" + error.localizedDescription }
            }
        }
    }

    func clear() {
        stop()
        playlistURL = nil
        songs.forEach { $0.discard() }
        album = Album()
        songs = []
    }
    func remove(_ index: Int) {
        guard songs.indices.contains(index) else { return }
        if transition || playingID == songs[index].id { stop() }
        songs.remove(at: index).discard()
    }
    func move(_ index: Int, to destination: Int) {
        guard songs.indices.contains(index), songs.indices.contains(destination) else { return }
        if transition { stop() }
        let song = songs.remove(at: index)
        songs.insert(song, at: destination)
    }

    func savePlaylist(to url: URL) throws {
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        playlistURL = url
        scheduleSave()
    }

    func save() {
        let saver = NSSavePanel()
        saver.allowedContentTypes = [.json]
        saver.directoryURL = playlistURL?.deletingLastPathComponent()
        saver.nameFieldStringValue = playlistURL?.lastPathComponent ?? "音乐 CD.json"
        if saver.runModal() == .OK, let url = saver.url {
            do { try savePlaylist(to: url) }
            catch { notice = error.localizedDescription }
        }
    }
    func open() {
        let chooser = NSOpenPanel()
        chooser.allowedContentTypes = [.json]
        chooser.prompt = "打开并替换当前歌单"
        if chooser.runModal() == .OK, let url = chooser.url {
            do {
                let list = try JSONDecoder().decode(Playlist.self, from: Data(contentsOf: url))
                guard !list.tracks.isEmpty else { throw Problem("歌单为空") }
                add(list.tracks.map { URL(fileURLWithPath: $0) }, replacing: list, playlist: url)
            } catch { notice = error.localizedDescription }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
        elapsed = 0
        duration = 0
        transition = false
        isPlaying = false
    }

    func play(_ song: Song, join: Bool = false) {
        if song.id == playingID && transition == join, let player {
            if isPlaying { player.pause(); isPlaying = false }
            else { isPlaying = player.play() }
            return
        }
        stop()
        do {
            var url = song.wav
            if join, let i = songs.firstIndex(of: song), i + 1 < songs.count {
                url = directory.appendingPathComponent("transition.wav")
                transitionGap = songs[i+1].info.pause ?? gap
                try Audio.transition(song, songs[i+1], gap: transitionGap, to: url)
                transition = true
            }
            let audio = try AVAudioPlayer(contentsOf: url)
            guard audio.play() else { throw Problem("请检查音频输出设备") }
            player = audio
            duration = audio.duration
            playingID = song.id
            isPlaying = true
        } catch { stop(); notice = error.localizedDescription }
    }
    func seek(_ value: Double) { player?.currentTime = value; elapsed = value }
    func syncPlayer() {
        if isPlaying, let player {
            elapsed = player.currentTime
            if !player.isPlaying { stop() }
        }
    }
    func step(_ delta: Int) {
        let list = plan.songs
        guard !list.isEmpty else { return }
        let i = list.firstIndex(where: { $0.id == playingID }) ?? (delta == 1 ? -1 : 0)
        play(list[(i + delta + list.count) % list.count])
    }

    func review() {
        guard !busy else { return }
        refresh()
        guard problem == nil, notice == nil else { return }
        stop()
        confirmedDrive = drive
        jobRate = speed
        reviewFeedback = nil
        panel = .review
        runChecks()
    }

    private func runChecks() {
        let current = plan, folder = directory
        reviewedList = activeList
        reviewedTracks = current.songs.map(\.id)
        reviewedFiles = current.songs.map { CacheStamp($0.wav) }
        checks = [Check("目标设备", drive?.name ?? "模拟刻录 · 不写入光盘"),
                  Check("盘片容量", "\(storage(current.audioBytes)) / \(storage(current.capacityBytes))"),
                  Check("写入速度", requestedRate)]
        if !discs.isEmpty { checks.insert(Check("当前分盘", discTitle), at: 0) }
        if !simulated, let warning = Safety.batteryWarning() {
            checks.append(Check("电源", warning, .warning, guidance: "建议连接电源后再确认写入。"))
        }
        if let guide = capacityGuide { checks.insert(guide.check, at: 2) }
        if let time = estimatedTime { checks.append(Check("理论写入", time + " · 不含封盘")) }
        if album.mode != .off {
            if let error = album.problem(current.songs.map(\.info)) {
                checks.append(Check("CD-Text", error, .blocked, guidance: "返回编辑 →「专辑」，修改提示的文字或关闭 CD-Text，再检查。"))
            } else if !simulated && drive?.cdText != true {
                checks.append(Check("CD-Text", "设备未报告文字写入支持", .blocked, guidance: "返回编辑 →「专辑」，将 CD-Text 设为「关闭」并保存。也可更换刻录机。"))
            } else {
                do {
                    _ = try album.block(current.songs.map(\.info))
                    checks.append(Check("CD-Text", album.mode.rawValue + " · " + album.title))
                } catch { checks.append(Check("CD-Text", error.localizedDescription, .blocked, guidance: "返回编辑 →「专辑」，精简文字或关闭 CD-Text，再检查。")) }
            }
        }
        checking = true
        inspection?.cancel()
        inspection = Task {
            let job = Task.detached { try Check.scan(current, folder: folder) }
            do {
                let scanned = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
                guard !Task.isCancelled, panel == .review else { return }
                checks += scanned
            } catch {
                guard !Task.isCancelled, panel == .review else { return }
                checks.append(Check("音轨检查", error.localizedDescription, .blocked, guidance: "返回编辑，确认文件可读后重新体检。"))
            }
            checking = false
        }
    }

    func leaveReview() {
        if panel == .review && !loading.isEmpty { importTask?.cancel() }
        inspection?.cancel()
        checking = false
        panel = nil
    }

    // A separate dry check: no DRBurn, no layout submission, no job history.
    // Releasing the device may remount the disc, so expire the review first.
    func testRecorder() {
        guard panel == .review, !checking, loading.isEmpty, !simulated,
              let target = confirmedDrive, jobRate == speed else { return }
        leaveReview()
        do {
            let access = try RecorderAccess(target: target, speed: jobRate)
            access.release()
            notice = "\(target.name) · 光驱测试通过，未写入光盘。\n空白 CD-R · \(target.capacity) 扇区 · 请求写速 \(CDRate.label(jobRate))。\n若出现系统空白 CD 提示，请点「忽略」。准备好后重新选择「检查并刻录」。"
        } catch {
            notice = "光驱测试未通过，未写入光盘。\n" + error.localizedDescription
        }
    }

    func begin() {
        guard panel == .review, canBegin, jobRate == speed else { return }
        refresh()
        guard panel == .review, canBegin, jobRate == speed else { return }
        liveRate = nil
        peakRate = nil
        progress = 0
        abortRequested = false
        powerAlert = nil
        if !simulated, let alert = Safety.batteryWarning(), !checks.contains(where: { $0.id == "电源" }) {
            checks.append(Check("电源", alert, .warning, guidance: "请接通电源后重新确认。"))
            return
        }
        record = JobRecord(kind: simulated ? .demo : .burn, reference: DiscReference(plan, playlist: activeList),
                           device: drive?.name ?? "模拟刻录", medium: drive?.disc?.kind ?? "模拟盘片",
                           checks: checks.map { $0.id + "  " + $0.message }, rate: rateSummary)
        clock.reset(at: ProcessInfo.processInfo.systemUptime)
        phase = "正在检查音轨"
        panel = .progress
        do {
            guard reviewedTracks == plan.songs.map(\.id), reviewedList == activeList, reviewedFiles == plan.songs.map({ CacheStamp($0.wav) }),
                  reviewedFiles.allSatisfy({ $0.valid }) else {
                throw Problem("体检后歌单或音轨发生变化，请重新检查。")
            }
            for song in plan.songs { try Audio.validate(song.wav, frames: song.frames) }
            let tracks = try Disc.layout(plan)
            if simulated {
                // Compress the demo, keeping it short even for slow speed choices.
                let step = jobRate == 0 ? 0.02 : 0.02 * sqrt(jobRate / (8 * CDRate.one))
                startTimer { studio in
                    studio.progress = min(1, studio.progress + step)
                    let part = studio.progress
                    if part < 0.15 { studio.phase = "检查 \(tracks.count) 条音轨" }
                    else if part < 0.8 { studio.phase = "模拟写入第 \(min(tracks.count, Int((part - 0.15) / 0.65 * Double(tracks.count)) + 1)) 轨" }
                    else if part < 0.94 { studio.phase = "模拟封盘" }
                    else if part < 1 { studio.phase = "检查曲目布局" }
                    else { studio.finish(true, "模拟完成", "已生成 \(tracks.count) 条 CD 音轨，容量检查通过。\n没有写入光盘，也没有执行物理回读。") }
                }
            } else {
                guard let target = confirmedDrive, target == drive else { throw Problem("请重新选择刻录机") }
                saveRecord()
                write = try WriteSession(target: target, plan: plan, speed: jobRate, layout: tracks, album: album)
                startTimer { $0.poll() }
            }
        } catch { finish(false, "未开始写入", error.localizedDescription) }
    }

    private func startTimer(_ action: @escaping @MainActor (Studio) -> Void) {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        guard running else { return }
        if verifying {
            readTask?.cancel()
            abortRequested = true
            phase = "正在停止回读…"
            return
        }
        if let write {
            guard !abortRequested else { return }
            abortRequested = true
            phase = "正在等待刻录机停止…"
            write.burn.abort()
        } else { finish(false, "已取消模拟", "没有写入光盘，当前歌单已保留。") }
    }

    private func poll() {
        guard let session = write else { return }
        let now = ProcessInfo.processInfo.systemUptime
        clock.tick(at: now, phase: phase, fraction: progress, writing: !abortRequested && phase.hasPrefix("正在写入"))
        if now - lastBatteryCheck > 10 {
            lastBatteryCheck = now
            powerAlert = Safety.batteryWarning()
        }
        let status = session.burn.status() ?? [:]
        let state = status[DRStatusStateKey] as? String
        liveRate = CDRate.current(status)
        if let liveRate { peakRate = max(peakRate ?? 0, liveRate) }
        if state == DRStatusStateDone {
            timer?.invalidate()
            session.release()
            record?.sealed = true
            record?.rate = rateSummary
            record?.result = "已封盘 · 验证未完成"
            record?.details = "可重新放入此盘，只读验盘。"
            saveRecord()
            startVerification(.optical(session.device), mode: verifyMode)
        } else if state == DRStatusStateFailed || !session.device.isValid() {
            let info = status[DRErrorStatusKey] as? [String:Any]
            let reason = info?[DRErrorStatusErrorStringKey] as? String ?? "设备已断开或写入中止"
            finish(false, abortRequested ? "已中止刻录" : "刻录失败", reason + "\n光盘可能已无法使用，请检查连接并换用空白 CD-R。")
        } else if !abortRequested {
            if [DRStatusStateSessionClose, DRStatusStateFinishing].contains(state ?? "") { phase = "正在封盘" }
            else if let track = status[DRStatusCurrentTrackKey] as? NSNumber { phase = "正在写入第 \(track) 轨" }
            else { phase = "正在准备光盘" }
            if let fraction = (status[DRStatusPercentCompleteKey] as? NSNumber)?.doubleValue, fraction.isFinite {
                progress = min(1, max(0, fraction))
            }
        }
    }

    func showHistory(recheck: Bool = false) {
        guard !busy || panel == .report else { return }
        stop()
        panel = .history
        refresh()
        referenceID = recheck ? record?.id : (songs.isEmpty ? history.first?.id : nil)
        readerID = drives.first { $0.id == selectedDrive && $0.disc?.blank == false }?.id
            ?? drives.first { $0.disc?.isCD == true && $0.disc?.blank == false }?.id
            ?? drives.first?.id ?? ""
    }

    private func persistHistory() {
        guard historyReadable else { return }
        do { try historyStore?.save(history); historyWarning = nil }
        catch { historyWarning = "历史未能保存到磁盘，请导出报告。\(error.localizedDescription)" }
    }

    private func saveRecord() {
        guard let record, (try? record.reference.validate()) != nil else { return }
        history.removeAll { $0.id == record.id }
        history.insert(record, at: 0)
        persistHistory()
    }

    func deleteSelected() {
        guard panel == .history, let referenceID else { return }
        history.removeAll { $0.id == referenceID }
        self.referenceID = songs.isEmpty ? history.first?.id : nil
        persistHistory()
    }

    func restoreSelected() {
        guard panel == .history, let referenceID,
              let list = history.first(where: { $0.id == referenceID })?.reference.playlist else { return }
        panel = nil
        selectedDrive = ""
        add(list.tracks.map { URL(fileURLWithPath: $0) }, replacing: list)
    }

    func verifySelected() {
        guard panel == .history, let original = reader else { return }
        refresh()
        readerWarning = nil
        guard validationIssue == nil, let reference = historyReference,
              let reader, original == reader,
              let device = Drive.devices().first(where: { $0.ioRegistryEntryPath() == reader.id }),
              Drive(device) == reader else {
            readerWarning = "设备或光盘已变化，请确认后再验盘。"
            return
        }
        verifyReference(reference, source: .optical(device), name: reader.name, medium: reader.disc?.kind ?? "CD")
    }

    func verifyReference(_ reference: DiscReference, source: VerificationSource, name: String, medium: String) {
        guard panel == .history, (try? reference.validate()) != nil else { return }
        record = JobRecord(kind: .check, reference: reference, device: name,
                           medium: medium, checks: [], rate: "只读验盘 · " + readMode.rawValue)
        panel = .progress
        startVerification(source, mode: readMode)
    }

    private func startVerification(_ source: VerificationSource, mode: VerifyMode) {
        guard let job = record else { return }
        verifying = true
        record?.tableStatus = "未验证"
        record?.audioStatus = "未回读"
        abortRequested = false
        powerAlert = nil
        phase = (job.sealed ? "已封盘 · " : "") + "正在读取曲目表"
        startTimer { studio in
            studio.clock.tick(at: ProcessInfo.processInfo.systemUptime, phase: studio.phase,
                              fraction: studio.progress, writing: false)
        }
        progress = 0
        clock.reset(at: ProcessInfo.processInfo.systemUptime)
        readTask = Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "校验音乐 CD")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let prefix = job.sealed ? "已封盘 · " : ""
            var tocText = "曲目表未验证"
            let folder = directory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                var table: Disc.TOC?
                for _ in 0..<20 {
                    try Task.checkCancellation()
                    table = try source.table(job.reference)
                    if table != nil { break }
                    try await Task.sleep(for: .milliseconds(500))
                }
                guard let table else { throw Problem("暂时读不到曲目表，请重新放入光盘再验盘。") }
                tocText = table.text
                record?.tableStatus = table.matches ? "通过 · \(job.reference.frames.count) 轨" : "不符"
                guard table.matches else {
                    finish(false, prefix + "曲目表不符", tocText + "\n音频未比对。请核实光盘与所选歌单或历史记录。")
                    return
                }
                if mode == .toc {
                    finish(true, prefix + "曲目表通过", "已核对 \(job.reference.frames.count) 轨的位置和总长度。\n音频未回读，可选择「完整回读」继续验盘。")
                    return
                }
                let before = try source.medium()
                phase = "正在核对本地参考音频"
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let currentTracks = songs
                let prepare = Task.detached { try job.reference.prepare(in: folder, current: currentTracks) }
                let layout = try await withTaskCancellationHandler(operation: { try await prepare.value }, onCancel: { prepare.cancel() })
                try Task.checkCancellation()
                guard try source.medium() == before, try source.table(job.reference)?.matches == true,
                      let node = before.node else {
                    throw Problem("盘片已变化或系统未提供读取设备，请检查后重新验盘。")
                }
                phase = prefix + mode.rawValue
                let update: @Sendable (Double) -> Void = { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.verifying, self.record?.id == job.id else { return }
                        self.progress = max(self.progress, value)
                    }
                }
                let compare = source.compare
                let task = Task.detached { try compare(node, layout, mode, update) }
                let outcome = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
                try Task.checkCancellation()
                guard try source.medium() == before, try source.table(job.reference)?.matches == true else {
                    throw Problem("设备或盘片发生变化，请重新验盘。")
                }
                let complete = outcome.skipped == 0
                let label = complete ? mode.rawValue + "通过" : "回读覆盖不完整"
                record?.audioStatus = label
                finish(complete, prefix + label, tocText + "\n" + outcome.summary +
                       (complete ? "" : "\n建议更换光驱复验或试听首尾。"))
            } catch {
                if Task.isCancelled || error is CancellationError {
                    record?.audioStatus = "已停止"
                    finish(false, prefix + "已停止验证", tocText + "\n本次验证未完成，停止验证不改变光盘内容。")
                } else {
                    let cause = (error as? Problem)?.cause
                    let title = cause == .mismatch ? "音频不一致" : cause == .unreadable ? "光盘读取失败" : "未完成验证"
                    record?.audioStatus = title
                    let tip = cause == .general ? "" : "\n请检查盘面和连接，重新验盘或换光驱复核。"
                    finish(false, prefix + title, tocText + "\n" + error.localizedDescription + tip)
                }
            }
        }
    }

    private func finish(_ ok: Bool, _ title: String, _ message: String) {
        timer?.invalidate()
        timer = nil
        write?.release()
        write = nil
        verifying = false
        readTask = nil
        if ok, record?.kind == .burn, record?.sealed == true, jobRate > 0, let device = record?.device {
            preferences?.set(jobRate, forKey: "verifiedSpeed:" + device)
        }
        reportOK = ok
        result = title
        details = message
        if record?.kind == .burn { record?.rate = rateSummary }
        record?.success = ok
        record?.result = title
        record?.details = message
        saveRecord()
        panel = .report
    }

    func export(_ item: JobRecord? = nil) {
        guard let report = item ?? record else { return }
        let saver = NSSavePanel()
        saver.nameFieldStringValue = "LumaBurn " + report.kind.rawValue + "报告.txt"
        if saver.runModal() == .OK, let url = saver.url {
            do { try report.report.write(to: url, atomically: true, encoding: .utf8) }
            catch { NSAlert(error: error).runModal() }
        }
    }
}
