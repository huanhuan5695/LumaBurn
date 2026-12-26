import SwiftUI

enum SplitStyle: String, CaseIterable {
    case order = "按曲序", balanced = "均衡时长", artist = "按歌手", album = "按专辑"
}

extension Plan {
    func volumes(style: SplitStyle, reserve: Int) throws -> [Range<Int>] {
        let limit = capacity - max(0,reserve) * 4500
        guard limit > 0, !songs.isEmpty else { throw Problem("请确认盘片容量并添加音乐。") }
        var groups = [Range<Int>]()
        func key(_ s: Song) -> String {
            switch style {
            case .artist: s.info.artist
            case .album: s.info.albumName ?? ""
            default: ""
            }
        }
        for (i,s) in songs.enumerated() {
            guard s.blocks <= limit, s.frames >= 176400 else { throw Problem("第 \(i+1) 轨过长或不足 4 秒，请检查安全预留和音轨长度。") }
            if let last = groups.last, !key(s).isEmpty, key(s) == key(songs[last.lowerBound]) {
                groups[groups.count-1] = last.lowerBound..<(i+1)
            } else { groups.append(i..<(i+1)) }
        }
        var prefix = [0]
        for i in songs.indices { prefix.append(prefix[i]+songs[i].blocks+pause(before:i)*75) }
        func fits(_ r: Range<Int>, _ cap: Int) -> Bool {
            r.count <= 99 && prefix[r.upperBound]-prefix[r.lowerBound]-pause(before:r.lowerBound)*75 <= cap
        }
        func pack(_ cap: Int) -> [Range<Int>] {
            var result = [Range<Int>]()
            func add(_ r: Range<Int>) {
                if let last = result.last, fits(last.lowerBound..<r.upperBound,cap) {
                    result[result.count-1] = last.lowerBound..<r.upperBound
                } else { result.append(r) }
            }
            for group in groups {
                if fits(group,cap) { add(group) }
                else { for i in group { add(i..<(i+1)) } }
            }
            return result
        }
        let packed = pack(limit)
        guard style == .balanced, packed.count > 1 else { return packed }
        var lo = songs.map(\.blocks).max() ?? 0, hi = limit
        while lo < hi {
            let mid = (lo+hi)/2
            if pack(mid).count <= packed.count { hi = mid } else { lo = mid+1 }
        }
        return pack(lo)
    }
}

struct SplitEditor: View {
    @Bindable var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var mode = SplitStyle.balanced
    @State private var reserve = true
    var body: some View {
        let full = Plan(songs:studio.songs,gap:studio.gap,capacity:studio.audioCapacity ?? 0)
        let result = Result { try full.volumes(style:mode,reserve:reserve ? studio.reserveMinutes : 0) }
        VStack(alignment:.leading,spacing:17) {
            Label(ui("智能分盘","Split discs","ディスク分割"),systemImage:"opticaldisc.fill").font(.title.bold())
            Picker(ui("方式","Mode","モード"),selection:$mode) { ForEach(SplitStyle.allCases,id:\.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            Toggle("每张预留 \(studio.reserveMinutes) 分钟", isOn:$reserve)
            Text("保持原曲序。按歌手或专辑时，尽量把相邻同组曲目放在一张盘。").foregroundStyle(muted)
            switch result {
            case .failure(let error): Text(error.localizedDescription).foregroundStyle(warning)
            case .success(let list):
                ScrollView {
                    VStack(spacing:14) {
                        ForEach(list.indices,id:\.self) { i in
                            let r = list[i]
                            let p = Plan(songs:Array(full.songs[r]),gap:full.gap,capacity:full.capacity)
                            VStack(alignment:.leading,spacing:7) {
                                HStack {
                                    Text("DISC \(i+1) / \(list.count)").bold().foregroundStyle(accent)
                                    Text("第 \(r.lowerBound+1)–\(r.upperBound) 轨")
                                    Spacer()
                                    Text(timecode(Double(p.blocks)/75,roundUp:true)).monospacedDigit()
                                }
                                LevelStrip(fraction:Double(p.blocks)/Double(p.capacity))
                                Text((p.songs.first?.displayName ?? "") + "  →  " + (p.songs.last?.displayName ?? "")).lineLimit(1).foregroundStyle(muted)
                            }
                        }
                    }.padding(16)
                }.frame(height:225).background(DisplayGlass()).bezel()
                Button(ui("应用分盘 · 逐张确认刻录","Apply and confirm each disc separately","適用して各ディスクを個別に確認")) { studio.discs = list; studio.discIndex = 0; dismiss() }
                    .buttonStyle(ActionStyle(primary:true)).disabled(list.count < 2)
            }
            HStack {
                Button(ui("关闭","Close","閉じる")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !studio.discs.isEmpty { Button(ui("恢复整张歌单","Full playlist","全曲に戻る")) { studio.discs = []; dismiss() } }
            }
        }.padding(24).frame(width:540).foregroundStyle(ink).background(Titanium())
    }
}
