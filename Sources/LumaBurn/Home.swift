import SwiftUI

struct Home: View {
    @Bindable var studio: Studio
    @Bindable var bench: Workbench
    @AppStorage("language") var l = Language.zh
    @State private var audio = false
    @State private var assist = false
    @State private var history = false
    @State private var eraseText = ""
    @State private var targetDrop = false
    private let scan = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if audio {
                Workspace(studio: studio, home: { studio.stop(); audio = false; bench.refresh() },
                    mp3: {
                        studio.stop()
                        bench.open(.mp3)
                        bench.add(studio.songs.map(\.source))
                        audio = false
                    })
            } else {
                VStack(spacing: 0) {
                    top
                    Seam()
                    HStack(spacing: 0) {
                        rail.frame(width: 196)
                        Divider()
                        VStack(alignment:.leading,spacing:14) {
                            HStack {
                                Text(l.title(bench.kind)).font(.title2.bold()).stamped()
                                Spacer()
                                if bench.kind != .rip { drive }
                            }
                            Text(l.hint(bench.kind)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                            if bench.kind != .rip { lcd }
                            if bench.kind != .erase { files } else {
                                Toggle(l("完整擦除","Full erase","完全消去"),isOn:$bench.full)
                                Spacer()
                            }
                            if bench.confirmed == nil { recommendation }
                            if !bench.busy, let error = bench.issue, bench.kind != .rip, bench.target != nil {
                                Label(error,systemImage:"exclamationmark.triangle.fill").foregroundStyle(warning)
                            }
                        }.padding(21).disabled(bench.busy || bench.confirmed != nil)
                    }
                    Seam()
                    footer
                }
                .foregroundStyle(ink).background(Titanium().ignoresSafeArea()).preferredColorScheme(.dark).tint(accent)
                .frame(minWidth: 960,minHeight: 680)
                .onReceive(scan) { _ in bench.refresh() }
                .sheet(isPresented:$assist) { assistant }
                .sheet(isPresented: $history) {
                    VStack {
                        Text(l("数据任务记录","Activity","履歴")).font(.title2.bold())
                        List(bench.results.indices,id:\.self) { i in Text(bench.results[i]).textSelection(.enabled) }
                        Button(l("关闭","Close","閉じる")) { history = false }
                    }.padding(20).frame(width:560,height:420)
                }
            }
        }.environment(\.locale,Locale(identifier:l == .zh ? "zh-Hans" : l == .ja ? "ja" : "en"))
    }

    var assistant: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(l("希望在哪儿使用光盘？","Where will you use the disc?","ディスクの用途を選択")).font(.title2.bold())
            option(.audio, l("普通 CD 机或车载音响","Standard CD player or car stereo","車載・家庭用 CD プレーヤー"))
            option(.mp3, l("支持 MP3 光盘的播放器","An MP3 disc player","MP3 ディスク対応プレーヤー"))
            option(.data, l("电脑上保存文件和视频","Keep files and video on a computer","パソコンでファイルを保存"))
            option(.video,l("客厅的 DVD 播放机","DVD player connected to a TV","家庭用 DVD プレーヤー"))
            option(.image,l("已准备好的 ISO 镜像","I have an ISO file","ISO ファイルがある"))
            Button(l("返回","Back","戻る")) { assist = false }.keyboardShortcut(.cancelAction)
        }.padding(24).frame(width:480).background(Titanium()).foregroundStyle(ink)
    }

    func option(_ k: ProjectKind, _ title: String) -> some View {
        Button {
            assist = false
            if k == .audio { audio = true; studio.refresh() }
            else if bench.kind != k { bench.open(k) }
        } label: {
            HStack {
                Image(systemName:k.icon).frame(width:24).foregroundStyle(accent)
                Text(title)
                Spacer()
                Text(l.title(k)).foregroundStyle(accent)
                Image(systemName:"chevron.right")
            }.padding(13).background(DisplayGlass()).bezel(7)
        }.buttonStyle(.plain)
    }

    @ViewBuilder var recommendation: some View {
        let items = bench.draft.items
        if bench.kind == .data && !items.isEmpty {
            if items.count == 1 && items.first?.pathExtension.lowercased() == "iso" {
                Button(l("想还原镜像？转到「写入镜像」","Write this ISO as a disc image","ISO イメージとして書き込む")) {
                    bench.open(.image); bench.add(items)
                }.buttonStyle(.link)
            } else if items.allSatisfy({ Audio.formats.contains($0.pathExtension.lowercased()) }) {
                Button(l("普通音响播放？添加到音乐 CD","For a CD player? Add to Audio CD","CD プレーヤー用に音楽 CD へ追加")) {
                    audio = true; studio.refresh(); studio.add(items)
                }.buttonStyle(.link)
            }
        }
    }

    var top: some View {
        HStack(spacing: 13) {
            DiscArt().frame(width: 34)
            Text("LumaBurn").font(.custom("HelveticaNeue-BoldItalic",size:27)).foregroundStyle(silver).stamped()
            Text("2.0").foregroundStyle(muted).monospacedDigit()
            Spacer()
            Vent().frame(width:126)
            Spacer()
            Button { assist = true } label: { Label(l("制作向导","Guide","ガイド"),systemImage:"wand.and.stars") }.buttonStyle(ActionStyle())
            Button { history = true } label: { Label(l("数据记录","Activity","履歴"),systemImage:"clock.arrow.circlepath") }.buttonStyle(ActionStyle())
            Picker("Language", selection:$l) { ForEach(Language.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
                .labelsHidden().frame(width:120)
        }.padding(.horizontal,20).frame(height:60).background(Titanium(trim:true).ignoresSafeArea(edges:.top))
        .disabled(bench.busy || bench.confirmed != nil)
    }

    var rail: some View {
        VStack(alignment:.leading,spacing:5) {
            ForEach(ProjectKind.allCases,id:\.self) { kind in
                if kind == .audio || kind == .rip {
                    Text(kind == .audio ? l("制作光盘","CREATE","作成") : l("光驱工具","TOOLS","ツール"))
                        .font(.caption.bold()).foregroundStyle(muted).padding(.top,13).padding(.leading,12)
                }
                Button {
                    if kind == .audio { audio = true; studio.refresh() }
                    else if kind != bench.kind { bench.open(kind) }
                } label: {
                    HStack(spacing:12) {
                        Image(systemName:kind.icon).frame(width:22).foregroundStyle(bench.kind == kind ? accent : muted)
                        Text(l.title(kind)).font(.system(size:14,weight:.medium))
                        Spacer()
                        if kind == .audio { Image(systemName:"chevron.right").foregroundStyle(muted) }
                    }.padding(.horizontal,12).frame(height:43).contentShape(Rectangle())
                        .background(bench.kind == kind ? vertical([0x326e96,0x143953]) : vertical([0x292f36,0x292f36]), in:RoundedRectangle(cornerRadius:6))
                }.buttonStyle(.plain)
            }
            Spacer()
            Text(l("老式车载或家用音响？\n请选择「音乐 CD」。","Older CD player?\nChoose Audio CD.","車載・家庭用なら\n「音楽 CD」がおすすめです。"))
                .font(.callout).foregroundStyle(muted).padding(10)
        }.padding(11).background(Color(rgb:0x292f36)).disabled(bench.busy || bench.confirmed != nil)
    }

    var drive: some View {
        HStack {
            Picker("Drive",selection:$bench.device) {
                Text(l("离线准备","Offline","オフライン")).tag("")
                ForEach(bench.targets) { d in Text(d.name + " · " + d.label).tag(d.id) }
                if !bench.device.isEmpty && bench.target == nil { Text(l("已断开","Disconnected","未接続")).tag(bench.device) }
            }.labelsHidden().frame(width:225)
            if let target = bench.target, bench.kind != .erase {
                Picker("Speed",selection:$bench.rate) {
                    Text(l("自动","Auto","自動")).tag(0.0)
                    ForEach(target.rates,id:\.self) { v in Text(String(format:"%.0f kB/s",v)).tag(v) }
                }.labelsHidden().frame(width:124)
            }
        }
    }
    var lcd: some View {
        let space = bench.target.map { Int64($0.free)*2048 }
        let used = bench.image?.bytes ?? 0
        let fraction = space.map { Double(used)/Double(max(1,$0)) } ?? 0
        return HStack(spacing:22) {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text(bench.target.map { $0.name + "  " + $0.firmware + "  " + $0.label } ?? l("未选择光驱","No drive selected","ドライブ未選択"))
                    Spacer()
                    if let space { Text(l("可写 ","Free ","空き ") + storage(space)) }
                }.lineLimit(1).foregroundStyle(muted)
                Text(bench.kind == .erase ? (bench.target?.label ?? "RW") : used > 0 ? storage(used) : "— MB")
                    .font(.system(size:35,weight:.medium,design:.monospaced)).foregroundStyle(fraction > 1 ? warning : accent)
                LevelStrip(fraction:min(1,fraction))
                Text(bench.kind == .erase ? l("不可撤销","Irreversible","取り消し不可") : l("以生成后的镜像大小为准","Final size after staging","作成後のイメージ容量"))
                    .font(.callout).foregroundStyle(muted)
            }
            DiscArt().frame(width:104)
        }.padding(16).background(DisplayGlass()).bezel()
    }

    var files: some View {
        VStack(spacing:0) {
            HStack {
                Text("\(bench.draft.items.count)").monospacedDigit().foregroundStyle(accent)
                if ![.image,.rip].contains(bench.kind) {
                    TextField("Volume",text:$bench.draft.name).frame(width:123).help("A-Z  0-9  _")
                }
                if bench.kind == .mp3 { Toggle(l("原样复制 MP3","Copy MP3 as is","MP3 をそのままコピー"),isOn:$bench.draft.passthrough) }
                if bench.kind == .video {
                    Picker("TV",selection:$bench.draft.ntsc) { Text("PAL").tag(false); Text("NTSC").tag(true) }.frame(width:125)
                }
                Spacer()
                Button(l("清空","Clear","クリア")) { bench.draft.items = [] }.buttonStyle(ActionStyle())
                Button { bench.pick() } label: { Label(l("添加","Add","追加"),systemImage:"plus") }.buttonStyle(ActionStyle(primary:true))
            }.padding(10).background(Titanium(trim:true))
            Seam()
            if bench.draft.items.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:bench.kind.icon).font(.largeTitle)
                    Text(l("把文件拖到这里","Drop files here","ファイルをドロップ"))
                    if bench.kind == .mp3 && !studio.songs.isEmpty {
                        Button(l("从音乐 CD 导入原文件","Use source files from Audio CD","音楽 CD の元ファイルを使用")) { bench.add(studio.songs.map(\.source)) }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(muted)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(bench.draft.items, id:\.self) { item in
                            HStack {
                                Image(systemName:item.hasDirectoryPath ? "folder" : "doc").foregroundStyle(accent)
                                Text(item.lastPathComponent).lineLimit(1).truncationMode(.middle).help(item.path)
                                Spacer()
                                Button { if let i = bench.draft.items.firstIndex(of:item),i>0 { bench.draft.items.swapAt(i,i-1) } } label:{ Image(systemName:"arrow.up") }
                                    .disabled(bench.draft.items.first == item)
                                Button { bench.draft.items.removeAll { $0 == item } } label:{ Image(systemName:"xmark") }
                            }.padding(10).buttonStyle(.plain)
                            Seam()
                        }
                    }
                }
            }
        }.background(paper).bezel().overlay { if targetDrop { RoundedRectangle(cornerRadius:9).stroke(accent,lineWidth:2) } }
        .dropDestination(for:URL.self) { urls,_ in
            guard !bench.busy && bench.confirmed == nil else { return false }
            bench.add(urls); return true
        } isTargeted: { targetDrop = $0 }
    }

    @ViewBuilder var footer: some View {
        HStack(spacing:16) {
            if bench.busy {
                if bench.writing { ProgressView(value:bench.progress).frame(width:150) }
                else { ProgressView().controlSize(.small) }
                Text(bench.message).lineLimit(2)
                Spacer()
                if !bench.writing { Button(l("停止","Stop","停止")) { bench.cancel() }.buttonStyle(ActionStyle()) }
            } else if let target = bench.confirmed {
                let erase = bench.kind == .erase
                VStack(alignment:.leading) {
                    Text(target.name + " · " + target.label + " · " + (erase ? (bench.full ? "FULL" : "QUICK") : storage(bench.image?.bytes))).bold()
                    Text(erase ? l("永久清空整盘，请输入 ERASE","All contents lost. Type ERASE","全消去するには ERASE と入力") : l("写入、封盘并请求系统验证。保持连接。","Write, close and request verification.","書き込み後に検証します。")).foregroundStyle(warning)
                    if let alert = Safety.batteryWarning() { Text(alert).foregroundStyle(warning) }
                }
                Spacer()
                if erase { TextField("ERASE",text:$eraseText).frame(width:96) }
                Button(l("返回","Back","戻る")) { bench.confirmed = nil }.buttonStyle(ActionStyle())
                Button(erase ? l("确认擦除","Erase disc","消去する") : l("确认写入","Burn disc","書き込む")) { bench.begin(eraseConfirmation:eraseText) }
                    .buttonStyle(ActionStyle(burn:true)).disabled(erase && eraseText != "ERASE")
            } else {
                VStack(alignment:.leading) {
                    if bench.message.isEmpty {
                        Text(bench.kind == .erase ? l("请选择目标光驱","Select a drive","ドライブを選択") : l("项目自动保存在本机","Project saved locally","プロジェクトは自動保存されます")).foregroundStyle(muted)
                    } else {
                        ScrollView { Text(bench.message).font(.callout).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:58)
                    }
                    if let file = bench.location {
                        Button(l("在访达显示","Show in Finder","Finder で表示")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    }
                }
                Spacer()
                if bench.image != nil { Button(l("导出 ISO","Save ISO","ISO 保存")) { bench.export() }.buttonStyle(ActionStyle()) }
                if bench.kind != .erase {
                    Button(bench.kind == .rip ? l("提取 WAV","Extract WAV","WAV 抽出") : l("准备镜像","Build image","イメージ作成")) { bench.prepare() }
                        .buttonStyle(ActionStyle(primary:true)).disabled(bench.draft.items.isEmpty)
                }
                if bench.kind != .rip {
                    Button(bench.kind == .erase ? l("检查擦除","Review erase","消去確認") : l("检查并刻录","Review burn","書き込み確認")) {
                        eraseText = ""; bench.confirm()
                    }.buttonStyle(ActionStyle(burn:true)).disabled(bench.target == nil || bench.issue != nil)
                }
            }
        }.padding(.horizontal,21).frame(minHeight:86,maxHeight:100).background(Titanium(trim:true))
    }
}
