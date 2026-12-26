import SwiftUI
import UniformTypeIdentifiers

struct QualitySheet: View {
    @Bindable var studio: Studio
    let songID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var operation = ""
    @State private var result = ""
    @State private var failed = false
    @State private var replaceTrack = true
    @State private var exportedURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            if let song = studio.songs.first(where: { $0.id == songID }) {
                HStack(spacing: 12) {
                    DiscArt().frame(width: 46)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ui("CD 音质转换","CD conversion","CD 音質変換")).font(.title2.bold()).stamped()
                        Text(song.source.lastPathComponent).foregroundStyle(muted)
                            .lineLimit(1).truncationMode(.middle).help(song.source.path)
                    }
                }
                VStack(spacing: 13) {
                    spec(ui("原始音频","Source","ソース"), song.original.codec)
                    spec(ui("原始规格","Format","形式"), song.original.summary)
                    Seam()
                    spec(ui("预计输出响度","Output loudness","出力音量"), song.levelText)
                    spec(ui("原音采样峰值","Source peak","ピーク"), song.meter.peak.map { String(format: "%.1f dBFS", $0) } ?? "静音")
                    spec(ui("响度增益","Gain","ゲイン"), song.gain == 0 ? "保持原音" : song.gainText)
                    Seam()
                    spec(ui("刻录格式","Disc format","ディスク形式"), "CD-DA · 线性 PCM")
                    spec(ui("输出规格","Output","出力形式"), "44.1 kHz · 16 bit · 双声道")
                    spec(ui("转换状态","Conversion","変換状態"), song.original.matchesCD ? "原生达标 · 无需重采样" : "已自动转换 · 规格已核对")
                }.padding(16).background(DisplayGlass()).bezel()

                VStack(alignment: .leading, spacing: 7) {
                    Text("这首歌已可直接刻录。只有更新了源文件或需要修复音轨时，才需要重新生成。")
                    if song.original.rate != 44100 {
                        Text("重采样使用最高质量模式（Mastering）。")
                    }
                    if song.original.channels == 1 { Text("原音频为单声道，左右声道播放相同内容。") }
                    if song.original.isLossy { Text("转为 WAV 无法恢复有损压缩时丢失的细节。") }
                    if song.clipped { Text("检测到峰值超出范围，可能出现削波失真。").foregroundStyle(warning) }
                }.font(.callout).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                if song.exportedAndReplaced {
                    HStack {
                        Label("已导出并替换，源文件已保留。", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(accent)
                        Spacer()
                        reveal(song.source)
                    }.font(.callout)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(ui("导出后用 WAV 替换歌单中的这一首","Replace this playlist track with the WAV","書き出した WAV に置換する"), isOn: $replaceTrack)
                            .toggleStyle(.checkbox).disabled(!operation.isEmpty)
                        Text(replaceTrack ? "保留磁盘上的源文件，曲序、歌曲信息和停顿不变。" : "只另存一份 WAV，当前歌单不变。")
                            .font(.callout).foregroundStyle(muted)
                        if replaceTrack && song.gain != 0 {
                            Text("当前响度调整会写入 WAV，替换后不会重复调节。").font(.callout).foregroundStyle(muted)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
                if !operation.isEmpty {
                    HStack { ProgressView().controlSize(.small); Text(operation) }
                } else if !result.isEmpty {
                    HStack {
                        Text(result).foregroundStyle(failed ? warning : accent)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let exportedURL {
                            Spacer()
                            reveal(exportedURL)
                        }
                    }.font(.callout)
                }
                HStack {
                    Button(ui("关闭","Close","閉じる")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(ui("从原文件重新生成","Rebuild from source","元ファイルから再作成")) {
                        perform("正在重新生成音轨…") {
                            try await studio.reconvert(song)
                            return "已更新这首歌的刻录音轨。"
                        }
                    }.buttonStyle(ActionStyle())
                    Button(song.exportedAndReplaced ? "已导出" : (replaceTrack ? ui("导出并替换…","Export & replace…","書き出して置換…") : ui("导出 WAV…","Export WAV…","WAV 書き出し…"))) {
                        export(song)
                    }.buttonStyle(ActionStyle(primary: true)).disabled(song.exportedAndReplaced)
                }.disabled(!operation.isEmpty)
            } else {
                Button(ui("关闭","Close","閉じる")) { dismiss() }.buttonStyle(ActionStyle())
            }
        }.frame(width: 428).padding(24).foregroundStyle(ink).background(Titanium())
            .preferredColorScheme(.dark).interactiveDismissDisabled(!operation.isEmpty)
    }

    private func reveal(_ url: URL) -> some View {
        Button("在访达中显示") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }.buttonStyle(.link).fixedSize()
    }

    private func spec(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(muted)
            Spacer()
            Text(value).foregroundStyle(accent).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }

    private func perform(_ title: String, action: @escaping @MainActor () async throws -> String) {
        guard operation.isEmpty else { return }
        operation = title
        exportedURL = nil
        failed = false
        Task { @MainActor in
            defer { operation = "" }
            do { result = try await action() }
            catch { failed = true; result = error.localizedDescription }
        }
    }

    private func export(_ song: Song) {
        guard operation.isEmpty, !song.exportedAndReplaced else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        let suggestion = studio.suggestedWAV(for: song)
        panel.directoryURL = suggestion.deletingLastPathComponent()
        panel.nameFieldStringValue = suggestion.lastPathComponent
        let replace = replaceTrack
        panel.prompt = replace ? "导出并替换" : "导出"
        panel.message = replace ? "导出成功后，歌单将改用这个 WAV 文件。原音乐文件会保留。" : "另存 WAV 副本，保留当前歌单。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform("正在导出并核对 WAV…") {
            try await studio.exportTrack(song, to: url, replaceTrack: replace, replaceExisting: true)
            if replace { return studio.playlistURL == nil ? "" : "按 ⌘S 可更新歌单文件。" }
            exportedURL = url
            return "已另存 WAV，歌单未变。"
        }
    }
}
