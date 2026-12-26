import SwiftUI

struct HistoryView: View {
    @Bindable var studio: Studio
    @State private var deleting = false
    @State private var replacing = false
    private var selected: JobRecord? { studio.history.first { $0.id == studio.referenceID } }

    private func row(_ job: JobRecord?) -> some View {
        let active = studio.referenceID == job?.id
        return Button { studio.referenceID = job?.id } label: {
            HStack(spacing: 10) {
                Image(systemName: job == nil ? "music.note.list" : job?.kind == .check ? "checkmark.magnifyingglass" : "opticaldisc")
                    .frame(width: 18).foregroundStyle(active ? ink : accent)
                VStack(alignment: .leading, spacing: 5) {
                    Text(job?.reference.title ?? "当前歌单").fontWeight(.semibold).lineLimit(1)
                    if let job {
                        Text(job.kind.rawValue + " · " + job.date.formatted(date: .numeric, time: .shortened))
                            .font(.caption).foregroundStyle(active ? ink : muted).lineLimit(1)
                    } else {
                        Text("仅用于比对 · \(studio.songs.count) 轨").font(.caption).foregroundStyle(muted)
                    }
                }
                Spacer(minLength: 0)
                if let job { Indicator(color: job.success ? accent : warning) }
            }.padding(.horizontal, 12).frame(height: 58)
                .background(active ? vertical([0x285d81,0x143b59]) : vertical([0x282e35,0x1c2026]))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                DiscArt().frame(width: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ui("历史与验盘","History","履歴と検証")).font(.title2.bold()).stamped()
                    Text(ui("选择一份记录或当前歌单，与光盘比对。验盘只读取，不写入。","Compare a record or playlist with a disc. Read only.","履歴または曲順と照合します。読み取り専用です。")).foregroundStyle(muted)
                }
                Spacer()
                Button(ui("完成","Done","完了")) { studio.panel = nil; studio.refresh() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            }
            if let warningText = studio.historyWarning { Text(warningText).foregroundStyle(warning) }
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 0) {
                    row(nil)
                    Seam()
                    HStack {
                        Text(ui("任务记录","Job history","履歴")).font(.headline)
                        Spacer()
                        Text("\(studio.history.count) 项").foregroundStyle(muted)
                    }.padding(12)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if studio.history.isEmpty {
                                Text("完成一次模拟或刻录后，\n记录会显示在这里。").multilineTextAlignment(.center).foregroundStyle(muted).padding(.top, 66)
                            }
                            ForEach(studio.history) { job in row(job); Seam() }
                        }
                    }
                }.frame(width: 220).background(paper).bezel()
                VStack(alignment: .leading, spacing: 12) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let ref = studio.historyReference {
                                Text(ref.title).font(.headline).lineLimit(2)
                                Text(ref.summary + " · " + storage(Int64(ref.blocks) * 2352)).monospacedDigit().foregroundStyle(accent)
                                if let job = selected {
                                    Divider()
                                    Text(job.device + " · " + job.medium).foregroundStyle(muted)
                                    Text(job.rate).foregroundStyle(muted)
                                    Text(job.result).fontWeight(.semibold).foregroundStyle(job.success ? accent : warning)
                                    Text(job.details).textSelection(.enabled)
                                } else { Text("比对当前歌单中的音频、曲序和停顿。").foregroundStyle(muted) }
                                Divider()
                                ForEach(ref.playlist.tracks.indices, id: \.self) { i in
                                    let title = ref.playlist.info?[i].title ?? ""
                                    Text("\(i+1). " + (title.isEmpty ? URL(fileURLWithPath: ref.playlist.tracks[i]).lastPathComponent : title)).lineLimit(1)
                                }
                            } else { Text("暂无参考歌单").foregroundStyle(muted) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
                    }.background(DisplayGlass()).bezel()
                    if let job = selected {
                        HStack {
                            Button("移除记录") { deleting = true }.buttonStyle(.plain).foregroundStyle(muted)
                            Spacer()
                            Button(ui("导出报告","Report","レポート")) { studio.export(job) }.buttonStyle(ActionStyle())
                            Button("恢复歌单") {
                                if studio.songs.isEmpty && studio.savedDraft == nil { studio.restoreSelected() }
                                else { replacing = true }
                            }.buttonStyle(ActionStyle())
                        }
                    }
                    Seam()
                    HStack {
                        Picker("验盘光驱", selection: $studio.readerID) {
                            Text("选择光驱").tag("")
                            if !studio.readerID.isEmpty && studio.reader == nil { Text(ui("设备已断开","Disconnected","未接続")).tag(studio.readerID) }
                            ForEach(studio.drives) { drive in Text(drive.name).tag(drive.id) }
                        }
                        Button { studio.readerWarning = nil; studio.refresh() } label: { Image(systemName: "arrow.clockwise") }.help("刷新光驱与盘片")
                    }
                    Picker("验证方式", selection: $studio.readMode) {
                        ForEach(VerifyMode.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented).labelsHidden()
                    Text(studio.readMode.hint).font(.callout).foregroundStyle(muted)
                    HStack(spacing: 10) {
                        Text(studio.validationIssue ?? studio.readerWarning ?? "已识别 CD · 可只读验证")
                            .font(.callout).foregroundStyle(studio.validationIssue == nil && studio.readerWarning == nil ? accent : warning)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button(ui("开始验盘","Verify","検証開始")) { studio.verifySelected() }.buttonStyle(ActionStyle(primary: true))
                            .disabled(studio.validationIssue != nil).fixedSize()
                    }
                }.frame(width: 392)
            }.frame(height: 414)
            Text("记录仅保存在本机，包含文件路径。完整回读和抽样需要原音频或匹配的缓存。").font(.callout).foregroundStyle(muted)
        }
        .alert("移除这条记录？", isPresented: $deleting) {
            Button(ui("取消","Cancel","キャンセル"), role: .cancel) {}
            Button("移除", role: .destructive) { studio.deleteSelected() }
        } message: { Text("保留音乐文件、当前歌单和光盘内容。") }
        .alert("用这份记录替换当前歌单和草稿？", isPresented: $replacing) {
            Button(ui("取消","Cancel","キャンセル"), role: .cancel) {}
            Button("恢复歌单") { studio.restoreSelected() }
        } message: { Text("恢复成功后切回模拟模式，不会自动写入。") }
    }
}

extension VerifyMode {
    var hint: String {
        switch self {
        case .toc: return "仅核对曲目位置与总长度，不比对音频。"
        case .sample: return "比对每轨中间 1 秒，其他位置不会检查。"
        case .full: return "逐轨比对音频、停顿和扇区补齐，耗时较长。"
        }
    }
}
