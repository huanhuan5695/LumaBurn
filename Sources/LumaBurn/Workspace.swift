import SwiftUI
import UniformTypeIdentifiers

struct Workspace: View {
    @Bindable var studio: Studio
    var home: () -> Void = {}
    var mp3: () -> Void = {}
    @AppStorage("audioPro") private var pro = true
    @State private var targeted = false
    @State private var confirmClear = false
    @State private var showSplit = false
    @State private var showCover = false
    @State private var wave: Song?
    @State private var showAlbum = false
    @State private var showLevels = false
    @State private var showRates = false
    @State private var quality: Song?
    @State private var hoverID: UUID?
    @State private var dropID: UUID?
    let tick = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()
    let scan = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            header
            Seam()
            HStack(alignment: .top, spacing: 16) {
                library
                inspector.frame(width: 334)
            }.padding(.horizontal,18).padding(.vertical,16)
            Seam()
            HStack(spacing: 22) {
                player
                Button { studio.review() } label: {
                    Label(studio.simulated ? ui("模拟刻录","Simulate","シミュレーション") : ui("检查并刻录","Review & burn","確認して書き込む"), systemImage: studio.simulated ? "play.circle.fill" : "flame.fill")
                }.buttonStyle(ActionStyle(primary: true,large: true,burn: !studio.simulated))
                    .disabled(studio.problem != nil || studio.busy).frame(width: 334)
            }.padding(.horizontal, 20).frame(height: 86).background(Titanium(trim:true))
        }
        .foregroundStyle(ink).background(Titanium().ignoresSafeArea())
        .frame(minWidth: 940, minHeight: 680)
        .tint(accent).preferredColorScheme(.dark)
        .onReceive(tick) { _ in studio.syncPlayer() }
        .onReceive(scan) { _ in studio.refresh() }
        .sheet(isPresented: $showSplit) { SplitEditor(studio:studio) }
        .sheet(isPresented: $showCover) { CoverEditor(studio:studio) }
        .sheet(item:$wave) { song in WaveEditor(studio:studio, song:song) }
        .sheet(isPresented: $showAlbum) { AlbumEditor(studio: studio) }
        .sheet(isPresented: $showLevels) { LevelEditor(studio: studio) }
        .sheet(item: $quality) { song in
            QualitySheet(studio: studio, songID: song.id)
        }
        .sheet(isPresented: Binding(get: { studio.panel != nil }, set: { if !$0 && !studio.running { studio.panel = nil } })) {
            if let panel = studio.panel { JobSheet(studio: studio, panel: panel) }
        }
        .alert(ui("移除全部曲目？","Remove all tracks?","全曲を削除しますか？"), isPresented: $confirmClear) {
            Button(ui("取消","Cancel","キャンセル"), role: .cancel) {}
            Button(ui("清空歌单","Clear playlist","全曲削除"), role: .destructive) { studio.clear() }
        } message: { Text(ui("会一并移除自动保存的草稿，原始音乐文件和手动保存的歌单会保留。","This removes the draft. Your files and saved playlists are kept.","下書きも削除します。元ファイルと保存済みの曲順は残ります。")) }
        .alert(ui("音乐 CD","Audio CD","音楽 CD"), isPresented: Binding(get: { studio.notice != nil }, set: { if !$0 { studio.notice = nil } })) {
            Button(ui("好","OK","OK")) { studio.notice = nil }
        } message: { Text(studio.notice ?? "") }
    }

    var header: some View {
        HStack(spacing: 13) {
            Button(action: home) { Label(ui("工作台","Home","ホーム"), systemImage:"chevron.left") }.buttonStyle(ActionStyle())
            Text("LumaBurn").font(.custom("HelveticaNeue-BoldItalic",size: 27)).tracking(-0.8)
                .foregroundStyle(silver).stamped()
            Menu(ui("制作","Create","作成")) {
                Button(ui("智能分盘…","Split discs…","分割…")) { showSplit = true }
                Button(ui("专辑封套 PDF…","Cover PDF…","ジャケット PDF…")) { showCover = true }
                Button(ui("转为 MP3 光盘（添加原文件）","Add originals to MP3 disc","MP3 ディスクに元ファイルを追加"), action: mp3)
            }.fixedSize().disabled(studio.songs.isEmpty)
            Spacer()
            if studio.draftStatus.isEmpty { Vent().frame(maxWidth: 140) }
            else {
                Label(studio.draftStatus, systemImage: "internaldrive")
                    .font(.callout).foregroundStyle(studio.draftStatus.contains("失败") ? warning : muted)
            }
            Spacer()
            Button { studio.showHistory() } label: { Label(ui("历史与验盘","History","履歴と検証"), systemImage: "clock.arrow.circlepath") }.buttonStyle(ActionStyle())
                .keyboardShortcut("y").help("查看记录、恢复歌单或只读验证已刻录的音乐 CD")
            Button { studio.open() } label: { Label(ui("打开歌单","Open","開く"), systemImage: "folder.fill") }.buttonStyle(ActionStyle())
                .keyboardShortcut("o").help("打开保存的歌单并替换当前列表")
            Button { studio.save() } label: { Label(ui("保存歌单","Save","保存"), systemImage: "square.and.arrow.down.fill") }.buttonStyle(ActionStyle())
                .disabled(studio.songs.isEmpty).keyboardShortcut("s").help("保存路径、曲序、响度增益、间隔与专辑信息")
        }.padding(.horizontal, 22).frame(height: 60)
            .background(Titanium(trim:true).ignoresSafeArea(edges:.top)).disabled(studio.busy)
    }

    var library: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "music.note.list").font(.system(size: 17, weight: .semibold)).foregroundStyle(silver)
                Text(ui("刻录歌单","Playlist","曲順")).fixedSize().font(.system(size: 16, weight: .semibold)).stamped()
                Text("\(studio.plan.songs.count) 首").font(.system(size:12,weight:.semibold)).monospacedDigit()
                    .foregroundStyle(muted).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.black.opacity(0.45),in: Capsule())
                Spacer()
                if !studio.songs.isEmpty {
                    Button { showAlbum = true } label: { Label(ui("专辑","Album","アルバム"), systemImage: "text.badge.plus").fixedSize() }
                        .buttonStyle(ActionStyle()).help("编辑 CD-Text、歌曲资料和逐曲停顿")
                    Button { showLevels = true } label: { Label(ui("响度","Levels","音量"), systemImage: "waveform") }
                        .buttonStyle(ActionStyle()).help("匹配整张歌单的响度")
                    Button(ui("清空","Clear","クリア")) { confirmClear = true }.buttonStyle(ActionStyle())
                }
                Button { studio.pick() } label: { Label(ui("添加音乐","Add","追加"), systemImage: "plus").fixedSize() }
                    .buttonStyle(ActionStyle(primary: true)).keyboardShortcut("i")
            }.padding(.horizontal, 16).frame(height: 54).disabled(studio.busy)
                .background(vertical([0x515862,0x3a4048,0x292e34]))
            Seam()
            if !studio.discs.isEmpty {
                HStack {
                    Picker(ui("本次刻录","Current disc","対象ディスク"), selection:$studio.discIndex) {
                        ForEach(studio.discs.indices,id:\.self) { i in Text("DISC \(i+1) / \(studio.discs.count)").tag(i) }
                    }.fixedSize()
                    Spacer()
                    Text("编辑曲序或停顿后重新分盘").font(.callout).foregroundStyle(muted)
                    Button(ui("全部曲目","All tracks","全曲")) { studio.discs = [] }
                }.padding(9).disabled(studio.busy)
            }
            if !studio.songs.isEmpty {
                let plan = studio.plan
                HStack(spacing: 14) {
                    statistic(ui("歌曲总时长","Music time","演奏時間"), timecode(plan.musicSeconds.rounded()), icon: "clock")
                        .help("所有歌曲的净时长，不含另加的曲间停顿")
                    Divider()
                    statistic(ui("原文件合计","Source size","元の容量"), storage(plan.sourceBytes), icon: "doc.on.doc")
                        .help("按导入时的原文件大小逐曲相加，重复曲目也计入")
                    Divider()
                    statistic(ui("音乐 CD 占用","Audio CD size","CD 使用量"), storage(plan.audioBytes), icon: "opticaldisc")
                        .help("按 CD-DA 音频扇区计算，含曲间停顿和扇区补齐")
                }.frame(height: 40).padding(.horizontal, 20).padding(.vertical, 11)
                    .background(vertical([0x10171d,0x1c242c]))
                Seam()
            }
            ZStack {
                if studio.songs.isEmpty && studio.loading.isEmpty { empty }
                else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(studio.plan.songs.enumerated()), id: \.element.id) { index, song in
                                row(song, index + studio.discRange.lowerBound)
                            }
                        }
                    }.disabled(!studio.loading.isEmpty)
                }
                if !studio.loading.isEmpty {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.small)
                        Text(studio.loading).lineLimit(1).truncationMode(.middle).frame(maxWidth: 360)
                        Button(ui("取消","Cancel","キャンセル")) { studio.cancelImport() }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay { if targeted { RoundedRectangle(cornerRadius: 12).stroke(accent, style: StrokeStyle(lineWidth: 2,dash: [6])).padding(8) } }
            .dropDestination(for: URL.self) { urls, _ in
                guard !studio.busy, urls.allSatisfy(\.isFileURL) else { return false }
                studio.add(urls)
                return true
            } isTargeted: { targeted = $0 }
            Seam()
            if let device = studio.displayedDrive {
                HStack(spacing: 8) {
                    Image(systemName: "opticaldiscdrive").foregroundStyle(accent)
                    Text(device.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let disc = device.disc {
                        Text("\(disc.kind) · 数据容量 \(storage(disc.dataBytes))")
                        if let audio = disc.audioBytes {
                            Text("音频容量 \(storage(audio))")
                        }
                    } else {
                        Text("未识别到盘片")
                    }
                }.font(.callout).monospacedDigit().foregroundStyle(muted)
                    .padding(.horizontal, 14).frame(height: 37).lineLimit(1).minimumScaleFactor(0.85)
                    .background(vertical([0x2f343a,0x1c2025]))
                    .help("实际盘片总容量。数据按每扇区 2,048 字节计算，音乐 CD 按 2,352 字节计算。")
            }
        }.background(paper).bezel()
    }

    func statistic(_ title: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.callout).foregroundStyle(muted)
            Text(value).font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(accent)
        }.lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
    }

    var empty: some View {
        VStack(spacing: 13) {
            ZStack {
                Circle().fill(vertical([0x050607,0x23262b])).overlay(Circle().stroke(vertical([0x030507,0x50555d]),lineWidth:2))
                DiscArt().padding(12)
            }.frame(width: 164, height: 164).padding(.bottom, 4)
            if let draft = studio.savedDraft {
                Button("恢复上次歌单 · \(draft.tracks.count) 首") { studio.restoreDraft() }
                    .buttonStyle(ActionStyle(primary: true))
                Text("添加其他音乐将替换上次草稿").font(.callout).foregroundStyle(muted)
            }
            Text(ui("把音乐拖到这里","Drop music here","音楽をドロップ")).font(.system(size: 20, weight: .semibold)).stamped()
            Text("MP3   ·   FLAC   ·   WAV   ·   AAC   ·   ALAC   ·   AIFF")
                .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(muted)
            Button { studio.demo() } label: { Label(ui("载入示例歌单","Load demo tracks","サンプル曲を読み込む"),systemImage: "play.circle.fill") }
                .buttonStyle(ActionStyle()).padding(.top, 7)
        }.frame(maxWidth: .infinity,maxHeight: .infinity)
            .background(RadialGradient(colors: [Color(rgb:0x32383f),paper],center: .center,startRadius: 20,endRadius: 310))
    }

    func row(_ song: Song, _ i: Int) -> some View {
        let current = studio.playingID == song.id
        let track = i - studio.discRange.lowerBound
        let duplicate = studio.plan.duplicates[track]
        let guide = studio.capacityGuide
        let overDisc = guide?.firstBeyondDisc == track
        let crosses = guide?.firstBeyondLine == track
        return HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(muted.opacity(0.65))
            Text(String(format: "%02d", track + 1)).monospacedDigit().foregroundStyle(muted)
            Button { studio.play(song) } label: {
                Image(systemName: current && studio.isPlaying && !studio.transition ? "pause.fill" : "play.fill")
                    .font(.system(size:11,weight:.bold)).foregroundStyle(current ? accent : ink).frame(width: 29, height: 29)
                    .background(vertical([0x555c64,0x272d33]), in: Circle())
                    .overlay(Circle().stroke(.black.opacity(0.85)))
            }.buttonStyle(.plain).help("试听曲目")
            VStack(alignment: .leading, spacing: 4) {
                Text(song.displayName).help(song.source.lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 7) {
                    if overDisc || crosses {
                        Text(overDisc ? "超出容量" : "越过安全线")
                            .foregroundStyle(overDisc ? Color(rgb: 0xff8278) : warning).fixedSize()
                    }
                    Text(song.source.pathExtension.uppercased())
                    if let bytes = song.sourceBytes { Text(storage(bytes)).monospacedDigit() }
                    Text(song.original.matchesCD ? ui("原生达标","Native","標準") : ui("已转换","Converted","変換済")).foregroundStyle(accent)
                    if let duplicate { Text("同第 \(duplicate+1) 轨").foregroundStyle(warning) }
                    if song.gain != 0 { Text(song.gainText).foregroundStyle(accent) }
                    if song.clipped { Text(ui("可能削波","Clipping","クリップ")).foregroundStyle(.orange) }
                    if song.frames < 4 * 44100 { Text("不足 4 秒").foregroundStyle(.red) }
                }.font(.caption).foregroundStyle(muted).lineLimit(1)
            }
            Spacer(minLength: 2)
            Button { studio.stop(); wave = song } label: { Image(systemName:"waveform").frame(width:22,height:26) }
                .buttonStyle(.plain).foregroundStyle(accent).help("波形、静音与淡入淡出")
            Button { quality = song } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text(ui("CD 音质","CD audio","CD 音質"))
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(vertical([0x343e47, 0x182129])).bezel(5).fixedSize()
            }.buttonStyle(.plain).help("查看音频规格、转换为 CD 音质或导出 WAV")
            .accessibilityLabel("CD 音质 · \(song.name)")
            if i + 1 < studio.discRange.upperBound {
                Button { studio.play(song, join: true) } label: {
                    Image(systemName: "waveform.path").foregroundStyle(current && studio.transition ? accent : muted)
                        .frame(width: 26,height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).help("试听与下一首的衔接")
            } else {
                Color.clear.frame(width: 26, height: 28).accessibilityHidden(true)
            }
            Text(timecode(song.seconds)).monospacedDigit().foregroundStyle(muted).fixedSize()
            Button { studio.remove(i) } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 23,height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(muted).help("移除曲目")
        }.padding(.horizontal, 15).frame(height: 55)
        .background(current ? vertical([0x225980,0x113858]) : hoverID == song.id ? vertical([0x373e47,0x2b313a]) : vertical([0x24282d,0x1c2025]))
        .overlay(alignment:.bottom) { Seam() }
        .overlay(alignment:.leading) { if current { Rectangle().fill(accent).frame(width: 3) } }
        .contentShape(Rectangle()).onHover { hoverID = $0 ? song.id : nil }
        .contextMenu {
            Button("转换为 CD 音质…") { quality = song }
            Divider()
            Button(ui("上移","Move up","上へ")) { studio.move(i, to: i - 1) }.disabled(i == 0)
            Button(ui("下移","Move down","下へ")) { studio.move(i, to: i + 1) }.disabled(i + 1 >= studio.discRange.upperBound)
            Button("试听与下一首的衔接") { studio.play(song, join: true) }.disabled(i + 1 >= studio.discRange.upperBound)
            Divider()
            Button("移除") { studio.remove(i) }
        }
        .draggable(song.id.uuidString) { Text(song.name).padding(10).background(paper, in: RoundedRectangle(cornerRadius: 8)) }
        .overlay(alignment: .top) { if dropID == song.id { Rectangle().fill(accent).frame(height: 2) } }
        .dropDestination(for: String.self) { values, _ in
            guard let id = values.first, let index = studio.songs.firstIndex(where: { $0.id.uuidString == id }) else { return false }
            studio.move(index, to: i)
            return true
        } isTargeted: { dropID = $0 ? song.id : nil }
    }

    var player: some View {
        HStack(spacing: 6) {
            Button { studio.step(-1) } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(TransportStyle(size: 34)).help("上一首")
            Button {
                if let song = studio.current ?? studio.plan.songs.first { studio.play(song, join: studio.transition) }
            } label: {
                Image(systemName: studio.isPlaying ? "pause.fill" : "play.fill").offset(x: studio.isPlaying ? 0 : 1)
            }.buttonStyle(TransportStyle(size: 48,active: studio.isPlaying)).keyboardShortcut(.space,modifiers: [])
            Button { studio.step(1) } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(TransportStyle(size: 34)).help("下一首")
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(studio.transition ? "衔接试听 · \(studio.transitionGap) 秒间隔" : studio.current?.displayName ?? studio.plan.songs.first?.displayName ?? ui("暂无播放曲目","No track","曲なし"))
                        .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(timecode(studio.elapsed) + " / " + timecode(studio.current == nil ? (studio.plan.songs.first?.seconds ?? 0) : studio.duration))
                        .font(.system(size: 12,design:.monospaced)).foregroundStyle(accent)
                }
                Slider(value: Binding(get: { studio.elapsed }, set: { studio.seek($0) }), in: 0...max(1,studio.duration))
                    .controlSize(.mini).disabled(studio.current == nil)
            }.padding(.horizontal, 14).frame(height: 53).background(DisplayGlass()).bezel(7).padding(.leading, 12)
        }.disabled(studio.songs.isEmpty || studio.busy)
    }

    var inspector: some View {
        VStack(spacing: 14) {
            CapacityDisplay(studio: studio)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(ui("刻录设置","Settings","設定")).font(.system(size: 16,weight: .semibold)).stamped()
                    Spacer()
                    Button(pro ? ui("简洁模式","Basic","簡易") : ui("专业模式","Advanced","詳細")) { pro.toggle() }.buttonStyle(.link).font(.callout)
                    if pro {
                    Button { showRates = true } label: {
                        Label(ui("读写参数","Drive info","ドライブ情報"), systemImage: "speedometer").font(.callout)
                    }.buttonStyle(.plain).foregroundStyle(accent)
                        .popover(isPresented: $showRates, arrowEdge: .leading) { rateInfo }
                    }
                    Button { studio.refresh() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 20,height: 22)
                    }.buttonStyle(.plain).help("刷新刻录机")
                }.padding(.horizontal, 15).frame(height: 44)
                    .background(vertical([0x515862,0x3a4048,0x292e34]))
                Seam()
                setting(ui("刻录机","Recorder","ドライブ"), studio.simulated ? ui("模拟刻录","Simulate","シミュレーション") : studio.drive?.name ?? ui("设备已断开","Disconnected","未接続")) {
                    Picker(ui("刻录机","Recorder","ドライブ"), selection: $studio.selectedDrive) {
                        Text(ui("模拟刻录","Simulate","シミュレーション")).tag("")
                        if !studio.simulated && studio.drive == nil { Text(ui("设备已断开","Disconnected","未接続")).tag(studio.selectedDrive) }
                        ForEach(studio.drives) { drive in Text(drive.name).tag(drive.id) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                if studio.simulated {
                    Seam()
                    setting(ui("盘片时长","Capacity","収録時間"), "\(studio.minutes) 分钟") {
                        Picker(ui("盘片时长","Capacity","収録時間"), selection: $studio.minutes) {
                            Text(ui("74 分钟","74 min","74 分")).tag(74)
                            Text(ui("80 分钟","80 min","80 分")).tag(80)
                        }.pickerStyle(.inline).labelsHidden()
                    }
                }
                if pro {
                Seam()
                setting(ui("刻录速度","Speed","速度"), studio.requestedRate) {
                    Picker(ui("刻录速度","Speed","速度"), selection: $studio.speed) {
                        Text(studio.simulated ? ui("自动（模拟）","Auto (demo)","自動（デモ）") : ui("自动","Auto","自動")).tag(0.0)
                        ForEach(studio.rateOptions, id: \.self) { value in Text(CDRate.label(value)).tag(value) }
                    }.pickerStyle(.inline).labelsHidden()
                }.disabled(studio.rateOptions.isEmpty)
                Seam()
                setting(ui("曲间停顿","Gap","曲間"), studio.plan.pauseSummary) {
                    Picker(ui("曲间停顿","Gap","曲間"), selection: $studio.gap) {
                        ForEach(0...5, id: \.self) { value in Text("\(value) 秒").tag(value) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                } else {
                    Seam()
                    Text(studio.requestedRate + " · " + studio.plan.pauseSummary).padding(10).foregroundStyle(accent)
                }
            }.background(vertical([0x30353b,0x22262c])).bezel().disabled(studio.busy)
            VStack(alignment: .leading,spacing: 6) {
                if pro, let previous = studio.lastSpeed, studio.speed != previous {
                    Button("使用上次成功写速 " + CDRate.label(previous)) { studio.speed = previous }.buttonStyle(.link)
                }
                if studio.plan.blocks > studio.plan.capacity && studio.plan.capacity > 0 || studio.songs.count > 99 {
                    Button(ui("智能分盘…","Split discs…","分割…")) { showSplit = true }.buttonStyle(.link)
                }
                if !studio.simulated && studio.rateOptions.isEmpty && studio.drive?.problem == nil {
                    Text(ui("未获得可选写速，仅支持自动","No speeds reported. Using automatic speed.","速度情報なし。自動設定のみ。"))
                }
                if let estimate = studio.estimatedTime {
                    Label("理论写入 \(estimate) · 不含准备和封盘", systemImage: "clock").monospacedDigit()
                }
                if let issue = studio.problem, !studio.songs.isEmpty || !studio.simulated {
                    Label(issue,systemImage:"exclamationmark.triangle.fill").foregroundStyle(warning).lineLimit(2).help(issue)
                } else if let guide = studio.capacityGuide, guide.state == .caution {
                    Label(guide.warningText, systemImage:"exclamationmark.triangle.fill")
                        .foregroundStyle(warning).fixedSize(horizontal:false, vertical:true)
                } else {
                    Label(studio.simulated ? ui("模拟倍速仅供演示，不会写入光盘","Demo speed only. No disc will be written.","デモのため、書き込みません。") : ui("仅限空白 CD-R，写完自动封盘","Blank CD-R only. Finalizes automatically.","空の CD-R 専用。自動でファイナライズします。"), systemImage: studio.simulated ? "info.circle" : "opticaldisc")
                }
            }.font(.callout).foregroundStyle(Color(rgb:0xd0d6de)).stamped()
                .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,6)
            Spacer(minLength: 0)
        }
    }

    func setting<Content: View>(_ title: String, _ value: String, @ViewBuilder choices: () -> Content) -> some View {
        Menu(content: choices) {
            HStack(spacing: 10) {
                Text(title).foregroundStyle(ink).fixedSize()
                Spacer(minLength: 0)
                Text(value).foregroundStyle(accent).lineLimit(1).truncationMode(.middle)
                Image(systemName:"chevron.right").font(.system(size: 11,weight:.bold)).foregroundStyle(muted)
            }.font(.system(size: 13, weight: .medium)).stamped()
                .padding(.horizontal, 15).frame(height: 39).contentShape(Rectangle())
                .accessibilityElement(children: .combine)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel(title).accessibilityValue(value)
    }

    var rateInfo: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(ui("读写参数","Drive info","ドライブ情報")).font(.headline)
            LabeledContent(ui("目标","Target","対象"), value: studio.drive?.name ?? (studio.simulated ? ui("模拟刻录","Simulate","シミュレーション") : "已断开"))
            LabeledContent(ui("刻录速度","Speed","速度"), value: studio.requestedRate)
            if !studio.simulated {
                LabeledContent("CD-Text", value: studio.drive?.cdText == true ? "支持写入" : "未报告支持")
                LabeledContent("设备报告上限", value: studio.drive?.maximum.map(CDRate.label) ?? "未报告")
                LabeledContent("防缓存欠载", value: studio.drive.map { $0.underrun ? "自动启用" : "未报告支持" } ?? "未知")
            }
            Text(studio.simulated ? "4× 至 24× 为演示档位。切换到实体设备后会恢复自动，只列出当前空白 CD-R 支持的速度。" : "自动模式请求最高可用速度。手动选择的是目标上限，实际速度会随盘片和写入位置变化。")
                .font(.callout).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Divider()
            LabeledContent("光盘读取速度", value: "设备自动控制")
            Text("音源从本机读取。刻后可选曲目表、抽样或完整回读。读取速度由设备决定。")
                .font(.callout).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Text("音乐 CD 的 1× 约为 176.4 kB/s。").font(.caption).foregroundStyle(muted)
        }.frame(width: 302).padding(20).foregroundStyle(ink).background(paper)
    }

}
