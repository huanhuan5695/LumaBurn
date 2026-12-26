import SwiftUI

struct AlbumEditor: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var album: Album
    @State private var tracks: [TrackInfo]

    init(studio: Studio) {
        self.studio = studio
        _album = State(initialValue: studio.album)
        _tracks = State(initialValue: studio.songs.map(\.info))
    }

    private var validationError: String? {
        do { _ = try album.block(tracks); return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                DiscArt().frame(width: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ui("专辑与曲目","Album and tracks","アルバムと曲目")).font(.title2.bold()).stamped()
                    Text("只修改这份歌单，保留源文件标签。").foregroundStyle(muted)
                }
                Spacer()
                Picker("CD-Text", selection: $album.mode) {
                    ForEach(TextEncoding.allCases, id: \.self) { Text($0.rawValue) }
                }.fixedSize()
            }
            HStack {
                TextField(ui("专辑名称","Album title","アルバム名"), text: $album.title)
                TextField(ui("专辑歌手","Album artist","アーティスト"), text: $album.artist)
                Button(ui("填入空白歌手","Fill artist","歌手を補完")) {
                    for i in tracks.indices where tracks[i].artist.isEmpty { tracks[i].artist = album.artist }
                }.disabled(album.artist.isEmpty)
            }
            VStack(spacing: 0) {
                HStack {
                    Text("#").frame(width: 30)
                    Text(ui("歌曲名称","Title","曲名")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(ui("歌手","Artist","歌手")).frame(width: 168, alignment: .leading)
                    Text(ui("曲前停顿","Gap","曲間")).frame(width: 98)
                }.foregroundStyle(muted).padding(10).background(DisplayGlass())
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(tracks.indices, id: \.self) { i in
                            HStack {
                                Text(String(format: "%02d", i+1)).foregroundStyle(accent).monospacedDigit().frame(width: 30)
                                TextField("标题", text: $tracks[i].title).accessibilityLabel("第 \(i+1) 轨标题")
                                TextField(ui("歌手","Artist","歌手"), text: $tracks[i].artist).frame(width: 168).accessibilityLabel("第 \(i+1) 轨歌手")
                                if i == 0 { Text("首轨").foregroundStyle(muted).frame(width: 98) }
                                else {
                                    Picker(ui("曲前停顿","Gap","曲間"), selection: $tracks[i].pause) {
                                        Text("默认 \(studio.gap) 秒").tag(nil as Int?)
                                        ForEach(0...5, id: \.self) { Text("\($0) 秒").tag(Optional($0)) }
                                    }.labelsHidden().frame(width: 98)
                                }
                            }
                        }
                    }.padding(10)
                }.frame(height: 230)
            }.background(paper).bezel()
            let error = validationError
            let unsupported = !studio.simulated && studio.drive?.cdText != true && album.mode != .off
            Text(error ?? (unsupported ? "所选设备未报告 CD-Text 写入支持。可保存设置，刻录前需关闭或更换设备。" :
                 album.mode == .off ? "当前仅保存曲目资料和停顿，光盘不写入文字。" :
                 "写入歌曲名与歌手。显示取决于播放器，部分车机不支持日文。"))
                .foregroundStyle(error != nil || unsupported ? warning : muted).frame(height: 36, alignment: .leading)
            HStack {
                Button(ui("取消","Cancel","キャンセル")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(ui("保存设置","Save","保存")) { studio.edit(album, tracks: tracks); dismiss() }
                    .buttonStyle(ActionStyle(primary: true)).disabled(error != nil)
            }
        }.textFieldStyle(.roundedBorder).frame(width: 632).padding(24)
            .foregroundStyle(ink).background(Titanium()).preferredColorScheme(.dark)
    }
}

struct LevelEditor: View {
    let studio: Studio
    var fromReview = false
    @Environment(\.dismiss) private var dismiss
    @State private var mode = ListeningMode.car
    var body: some View {
        let gains = mode.gains(for: studio.songs)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("响度匹配", systemImage: "waveform").font(.title2.bold()).stamped()
                Spacer()
                if let before = LoudnessRange(studio.songs), let after = LoudnessRange(studio.songs, gains: gains) {
                    Text("响度差  \(before.formatted) → 预计 \(after.formatted)")
                        .monospacedDigit().foregroundStyle(after.needsReview ? warning : accent)
                }
            }
            Picker("模式", selection: $mode) {
                ForEach(ListeningMode.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().pickerStyle(.segmented)
            Text(mode == .original ? "移除所有增益，恢复原始 CD 音轨。" :
                 mode == .car ? "逐曲调整到接近 −16 LUFS，减少切歌时的音量差。" :
                 "整张歌单应用相同增益，保留曲目之间的强弱关系。")
                .foregroundStyle(muted)
            VStack(spacing: 0) {
                HStack {
                    Text("曲目")
                    Spacer()
                    Text("原音 LUFS").frame(width: 84)
                    Text("增益 dB").frame(width: 78)
                    Text("预计 LUFS").frame(width: 84)
                }.foregroundStyle(muted).padding(12).background(DisplayGlass())
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(Array(studio.songs.enumerated()), id: \.element.id) { i, song in
                            HStack {
                                Text("\(i+1)  " + song.displayName).lineLimit(1).truncationMode(.middle).help(song.displayName)
                                Spacer()
                                Text(song.meter.loudness.map { String(format: "%.1f", $0) } ?? "—").frame(width: 84)
                                Text(String(format: "%+.1f", gains[i])).frame(width: 78).foregroundStyle(muted)
                                Text(song.meter.loudness.map { String(format: "%.1f", $0 + gains[i]) } ?? "—").frame(width: 84).foregroundStyle(accent)
                            }
                        }
                    }.monospacedDigit().padding(12)
                }.frame(height: 215)
            }.background(paper).bezel()
            Text("从未均衡的音轨计算，最多提升 12 dB，调整时采样峰值上限为 −1 dBFS。应用后可直接试听，新增歌曲需重新匹配。")
                .foregroundStyle(muted).fixedSize(horizontal: false, vertical: true).font(.callout)
            HStack {
                Button(ui("取消","Cancel","キャンセル")) { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(fromReview ? "应用并重新体检" : "应用到当前歌单") {
                    studio.apply(mode, fromReview: fromReview)
                    dismiss()
                }.buttonStyle(ActionStyle(primary: true))
            }
        }.frame(width: 526).padding(24).foregroundStyle(ink).background(Titanium()).preferredColorScheme(.dark)
    }
}

struct InspectionView: View {
    @Bindable var studio: Studio
    @State private var showLevels = false

    private var issues: [Check] {
        studio.checks.filter { $0.state == .blocked } + studio.checks.filter { $0.state == .warning }
    }

    private func level(_ label: String, _ track: LoudnessRange.Track) -> some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(muted)
            Text("第 \(track.number) 轨").monospacedDigit().fixedSize()
            Text(track.title).lineLimit(1).truncationMode(.middle).help(track.title)
            Spacer(minLength: 4)
            Text(String(format: "%.1f LUFS", track.level)).monospacedDigit().fixedSize().foregroundStyle(accent)
        }.font(.callout)
    }

    private func issue(_ check: Check) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: check.state == .blocked ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                Text(check.id).bold().fixedSize()
                Spacer(minLength: 4)
                Text(check.message).monospacedDigit().multilineTextAlignment(.trailing)
            }.foregroundStyle(warning).fixedSize(horizontal: false, vertical: true)
            if let range = check.levels {
                level("最响", range.loudest)
                level("最轻", range.quietest)
            }
            if let guidance = check.guidance {
                HStack(spacing: 12) {
                    Text(guidance).font(.callout).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    if check.levels != nil && studio.canBegin {
                        Spacer(minLength: 0)
                        Button("调整响度…") { showLevels = true }.buttonStyle(ActionStyle()).fixedSize()
                    }
                }
            }
            Divider()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 14) {
                DiscArt().frame(width: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ui("刻录前体检","Preflight","書き込み前の確認")).font(.title2.bold()).stamped()
                    Text("\(studio.plan.songs.count) 轨  ·  " + timecode(Double(studio.plan.blocks)/75, roundUp: true)
                         + (studio.simulated ? "  ·  模拟盘片" : "  ·  空白 CD-R")).foregroundStyle(muted)
                }
                Spacer()
                if studio.checking || !studio.loading.isEmpty { ProgressView().controlSize(.small) }
                else {
                    let warnings = studio.checks.filter { $0.state == .warning }.count
                    Text(!studio.canBegin ? ui("需处理","Blocked","要確認") : warnings > 0 ? "\(warnings) 项提醒" : ui("检查通过","Ready","準備完了"))
                        .font(.headline).foregroundStyle(studio.canBegin && warnings == 0 ? accent : warning)
                }
            }
            ScrollView {
                VStack(spacing: 12) {
                    if studio.checking {
                        Text("正在逐轨核对音频内容和布局…").foregroundStyle(accent)
                    } else if !studio.loading.isEmpty {
                        Text(studio.loading).lineLimit(1).truncationMode(.middle).foregroundStyle(accent)
                    } else {
                        if let feedback = studio.reviewFeedback {
                            Text(feedback).foregroundStyle(accent).monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(issues) { check in issue(check) }
                    }
                    ForEach(studio.checks.filter { $0.state == .pass }) { check in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                            Text(check.id).foregroundStyle(muted).fixedSize()
                            Spacer(minLength: 4)
                            Text(check.message).monospacedDigit().multilineTextAlignment(.trailing)
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(16)
            }.frame(height: issues.isEmpty ? 252 : (studio.simulated ? 326 : 270)).background(DisplayGlass()).bezel()
                .sheet(isPresented: $showLevels) { LevelEditor(studio: studio, fromReview: true) }
            if !studio.simulated {
                Picker(ui("刻后验证","Verify","検証"), selection: $studio.verifyMode) {
                    ForEach(VerifyMode.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                Text(studio.verifyMode.hint).font(.callout).foregroundStyle(muted)
            }
            Text(studio.simulated ? ui("仅演示写入和封盘过程，不会操作刻录机或读取光盘音频。","Simulation only. No access to disc audio or writer.","デモのみ。ディスクへの読み書きはありません。") :
                 ui("系统提示插入空白 CD 时请点「忽略」。写入后自动封盘，不能追加。请勿合盖或断开设备。","Choose Ignore in the blank disc dialog. The CD will be finalized. Keep the lid open and drive connected.","空の CD の確認で「無視」を選びます。追記できません。接続を維持してください。"))
                .foregroundStyle(studio.simulated ? muted : warning).fixedSize(horizontal: false, vertical: true)
            HStack {
                if !studio.loading.isEmpty {
                    Button("取消调整") { studio.cancelImport() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                } else {
                    Button(ui("返回编辑","Edit","編集に戻る")) { studio.leaveReview() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                }
                Spacer()
                if !studio.simulated && studio.loading.isEmpty {
                    Button(ui("测试光驱（不写盘）","Test drive only","ドライブテスト")) { studio.testRecorder() }
                        .buttonStyle(ActionStyle()).disabled(studio.checking)
                        .help("仅测试光驱独占、空白 CD-R、容量和请求写速。不会写入光盘。")
                }
                Button(studio.simulated ? ui("开始模拟","Simulate","デモ開始") : ui("确认写入 CD-R","Burn CD-R","CD-R に書き込む")) { studio.begin() }
                    .buttonStyle(ActionStyle(primary: true, burn: !studio.simulated)).disabled(!studio.canBegin)
            }
        }.frame(width: 460)
    }
}
