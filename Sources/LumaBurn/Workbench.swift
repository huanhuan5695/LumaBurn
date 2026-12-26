import SwiftUI
import DiscRecording

enum Language: String, CaseIterable {
    case zh = "简体中文", en = "English", ja = "日本語"
    func callAsFunction(_ cn: String, _ en: String, _ ja: String) -> String {
        switch self { case .zh: cn; case .en: en; case .ja: ja }
    }
    func title(_ k: ProjectKind) -> String {
        switch k {
        case .audio: self("音乐 CD","Audio CD","音楽 CD")
        case .mp3: self("MP3 光盘","MP3 disc","MP3 ディスク")
        case .data: self("文件备份","Data disc","データ保存")
        case .image: self("写入镜像","ISO image","ISO イメージ")
        case .video: "DVD-Video"
        case .rip: self("音乐抓轨","Rip to WAV","CD 取り込み")
        case .copy: self("复制数据盘","Copy files","ディスク複製")
        case .erase: self("擦除光盘","Erase disc","ディスク消去")
        }
    }
    func hint(_ k: ProjectKind) -> String {
        switch k {
        case .audio: self("普通车载和家用 CD 机 · CD-DA","For conventional CD players","車載・家庭用 CD プレーヤー")
        case .mp3: self("仅用于支持 MP3 数据盘的播放器。转码需要 FFmpeg。","For MP3 disc players. Encoding requires FFmpeg.","MP3 対応機器用。変換には FFmpeg が必要です。")
        case .data: self("CD / DVD / 蓝光 · 保留文件夹结构，生成 ISO / UDF 镜像。","CD / DVD / Blu-ray · Preserve folders in ISO / UDF.","CD / DVD / BD にフォルダごと保存します。")
        case .image: self("按 2,048 字节扇区写入一个 ISO 镜像。","Write one ISO as 2,048-byte sectors.","ISO を 2,048 バイト単位で書き込みます。")
        case .video: self("制作顺序播放的 DVD。需 FFmpeg、dvdauthor 和 mkisofs。","Sequential playback. Requires FFmpeg, dvdauthor and mkisofs.","連続再生 DVD。FFmpeg、dvdauthor、mkisofs が必要です。")
        case .rip: self("在访达选择已挂载的音乐 CD 或 AIFF 音轨，导出为 44.1 kHz 立体声 WAV。","Select a mounted Audio CD or AIFF tracks in Finder for 44.1 kHz stereo WAV.","マウントされた音楽 CD または AIFF を選んで WAV に保存します。")
        case .copy: self("选择自有数据盘的文件与文件夹。准备完成后换入空白盘。仅复制文件内容。","Select files on your data disc. Swap to a blank disc after staging. File copy only.","元ディスクのファイルを選び、準備後に空のディスクへ交換します。")
        case .erase: self("擦除会清空整张可重写盘，请先备份。","Erases the entire rewritable disc. Back up first.","書き換え可能なディスクの全データを消去します。")
        }
    }
}

struct ContentDraft: Codable, Equatable {
    var items = [URL]()
    var name = "LUMABURN"
    var passthrough = false
    var ntsc = false
}

@MainActor @Observable final class Workbench {
    var kind: ProjectKind = .data
    var draft = ContentDraft() {
        didSet {
            guard draft != oldValue else { return }
            invalidate()
            if let data = try? JSONEncoder().encode(draft) { UserDefaults.standard.set(data, forKey: draftKey) }
        }
    }
    private var draftKey: String { "content-" + kind.rawValue }
    var targets = [OpticalTarget]()
    var device = "" { didSet { if oldValue != device { rate = 0; confirmed = nil } } }
    var target: OpticalTarget? { targets.first { $0.id == device } }
    var confirmed: OpticalTarget?
    var full = false
    var rate = 0.0
    var image: PreparedImage?
    var busy = false
    var writing = false
    var message = ""
    var progress = 0.0
    var location: URL?
    var results: [String] = UserDefaults.standard.stringArray(forKey: "dataResults") ?? []
    private var task: Task<Void,Never>?
    private var job: OpticalJob?
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("LumaBurn-media-" + UUID().uuidString)
    var issue: String? { target?.issue(kind: kind, blocks: image?.blocks ?? 0, rate: rate) }
    func open(_ k: ProjectKind) {
        guard !busy else { return }
        invalidate()
        kind = k
        let store = UserDefaults.standard.data(forKey: draftKey)
        draft = store.flatMap { try? JSONDecoder().decode(ContentDraft.self, from: $0) } ?? ContentDraft()
        device = ""
        full = false
        refresh()
    }
    func invalidate() {
        confirmed = nil
        image = nil
        message = ""
        location = nil
        try? FileManager.default.removeItem(at: root)
    }
    func mediaChanged(_ id: String) {
        if confirmed?.id == id { confirmed = nil; message = "盘片已变化，请重新确认。" }
    }
    func refresh() {
        guard !writing else { return }
        let current = Drive.devices().compactMap(OpticalTarget.read)
        if current != targets { targets = current }
        if let confirmed, target != confirmed { self.confirmed = nil; message = "设备或盘片变化，请重新核对。" }
        if rate != 0 && target?.rates.contains(rate) != true { rate = 0 }
    }
    func add(_ urls: [URL]) {
        guard !busy, kind != .erase, urls.allSatisfy(\.isFileURL) else { return }
        if kind == .image {
            guard urls.count == 1, urls.first?.pathExtension.lowercased() == "iso" else { message = "请选择一个 ISO 文件。"; return }
            draft.items = urls
        } else {
            var items = draft.items
            for url in urls where !items.contains(url) { items.append(url) }
            draft.items = items
        }
    }
    func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = kind != .image
        panel.canChooseDirectories = kind.acceptsFolder
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func cancel() { if !writing { task?.cancel() } }
    func prepare() {
        guard !busy, !draft.items.isEmpty else { return }
        var destination: URL?
        if kind == .rip {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            destination = folder
        }
        invalidate()
        busy = true
        let settings = draft, mode = kind, folder = root, dest = destination
        let update: MediaBuilder.Update = { [weak self] text in
            Task { @MainActor in if let self, self.busy && !self.writing { self.message = text } }
        }
        task = Task {
            defer { busy = false; task = nil }
            let work = Task.detached { () throws -> PreparedImage? in
                if let dest {
                    _ = try MediaBuilder.rip(settings.items, into: dest, update: update)
                    return nil
                }
                return try MediaBuilder.prepare(kind: mode, inputs: settings.items, folder: folder,
                    title: settings.name, ntsc: settings.ntsc, passthrough: settings.passthrough, update: update)
            }
            do {
                image = try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                message = image == nil ? "WAV ✓" : "SHA-256  " + (image?.digest ?? "")
                location = dest
            } catch {
                invalidate()
                message = Task.isCancelled ? "已停止。已导出的文件保留。" : error.localizedDescription
            }
        }
    }
    func export() {
        guard !busy, let image else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "LumaBurn.iso"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        task = Task {
            defer { busy = false; task = nil }
            let work = Task.detached {
                let temp = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: temp) }
                try image.check()
                try FileManager.default.copyItem(at: image.file, to: temp)
                guard try MediaBuilder.hash(temp) == image.digest else { throw Problem("导出校验失败。") }
                try FileManager.default.moveItem(at: temp, to: url)
            }
            do {
                try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                location = url
                message = "ISO ✓  " + url.lastPathComponent
            } catch { message = error.localizedDescription }
        }
    }
    func confirm() {
        guard !busy else { return }
        refresh()
        if let target, issue == nil { confirmed = target }
    }
    func begin(eraseConfirmation: String) {
        guard kind != .erase || eraseConfirmation == "ERASE" else { return }
        guard !busy, let selected = confirmed, selected == target, issue == nil else { return }
        let ready = image
        busy = true
        task = Task {
            defer { busy = false; writing = false; task = nil; job?.release(); job = nil; refresh() }
            do {
                if let ready {
                    message = "SHA-256…"
                    let work = Task.detached { try ready.check() }
                    try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                }
                try Task.checkCancellation()
                refresh()
                guard confirmed == selected, target == selected else { throw Problem("介质已改变，操作取消。") }
                confirmed = nil
                writing = true
                progress = 0
                message = selected.name
                let session = try OpticalJob(target: selected, image: ready, kind: kind, rate: rate, full: full)
                job = session
                while true {
                    try await Task.sleep(for: .milliseconds(150))
                    let status = session.status
                    let state = status[DRStatusStateKey] as? String
                    if state == DRStatusStateVerifying { session.verifying = true }
                    if state == DRStatusStateDone {
                        message = kind == .erase ? "擦除完成" : session.verifying ? "写入和系统验证完成" : "写入完成，未观察到验证阶段，请复核。"
                        break
                    }
                    if state == DRStatusStateFailed || !session.device.isValid() {
                        let detail = status[DRErrorStatusKey] as? [String:Any]
                        throw Problem((detail?[DRErrorStatusErrorStringKey] as? String) ?? "操作失败，请检查光驱和盘片。")
                    }
                    if let value = (status[DRStatusPercentCompleteKey] as? NSNumber)?.doubleValue, value.isFinite {
                        progress = min(1,max(0,value))
                    }
                    message = (state ?? selected.name) + " · \(Int(progress*100))%"
                }
            } catch { message = error.localizedDescription; confirmed = nil }
            results.insert(Date().formatted() + " · " + selected.name + " · " + selected.label + " · " + kind.rawValue + "\n" + message + "\n" + (ready?.digest ?? ""), at: 0)
            results = Array(results.prefix(50))
            UserDefaults.standard.set(results,forKey:"dataResults")
        }
    }
}

func ui(_ cn:String, _ en:String, _ ja:String) -> String {
    let language = Language(rawValue:UserDefaults.standard.string(forKey:"language") ?? "") ?? .zh
    return language(cn,en,ja)
}
