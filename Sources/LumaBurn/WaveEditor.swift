import AVFoundation
import SwiftUI

struct Fades: Codable, Equatable {
    var start = 0
    var end = 0
    var valid: Bool { (0...10).contains(start) && (0...10).contains(end) }
    var active: Bool { start != 0 || end != 0 }
    func scale(_ frame: Int, frames: Int) -> Float {
        let a = start == 0 ? 1 : Float(frame) / Float(min(frames,start*44100))
        let b = end == 0 ? 1 : Float(frames-1-frame) / Float(min(frames,end*44100))
        return min(1,a,b)
    }
}

extension Measurement {
    var quiet: (head: Double, tail: Double, longest: Double) {
        var run = 0, maximum = 0
        for level in waveform {
            run = level < 0.001 ? run+1 : 0
            maximum = max(maximum,run)
        }
        return (Double(waveform.prefix { $0 < 0.001 }.count)/10, Double(run)/10, Double(maximum)/10)
    }
}

struct WaveEditor: View {
    let studio: Studio
    let song: Song
    @Environment(\.dismiss) var dismiss
    @State private var fades = Fades()
    @State private var player: AVAudioPlayer?
    @State private var position = 0.0
    @State private var processing = false
    @State private var error = ""
    @State private var preview: Song?
    @State private var playing = false
    let tick = Timer.publish(every:0.10,on:.main,in:.common).autoconnect()

    var body: some View {
        let quiet = song.meter.quiet
        VStack(alignment:.leading,spacing:16) {
            Label(ui("音轨工作室","Track editor","トラック編集"),systemImage:"waveform").font(.title2.bold())
            Text(song.displayName).lineLimit(1).foregroundStyle(muted)
            GeometryReader { g in
                Canvas { ctx,size in
                    let bins = song.meter.waveform
                    let n = max(1,Int(size.width/3))
                    for i in 0..<n where !bins.isEmpty {
                        let first = i*bins.count/n
                        let last = max(first+1,(i+1)*bins.count/n)
                        let amplitude = bins[first..<last].max() ?? 0
                        let scale = fades.scale(i*song.frames/n,frames:song.frames)
                        let h = max(1,CGFloat(amplitude*scale)*size.height*0.95)
                        ctx.fill(Path(CGRect(x:CGFloat(i)*3,y:(size.height-h)/2,width:2,height:h)),
                            with:.color(amplitude >= 0.999 ? warning : accent))
                    }
                    ctx.fill(Path(CGRect(x:position/song.seconds*(size.width-1),y:0,width:1,height:size.height)),with:.color(ink))
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { v in
                    position = min(song.seconds,max(0,v.location.x/g.size.width*song.seconds))
                    player?.currentTime = position
                })
            }.frame(height:120).padding(10).background(DisplayGlass()).bezel()
            HStack {
                Text(timecode(position) + " / " + timecode(song.seconds)).monospacedDigit()
                Spacer()
                Button(ui("原音","Original","原音")) { listen(song.master) }
                Button(ui("处理后","Edited","編集後")) { render(save:false) }
                Button(ui("暂停","Pause","一時停止")) { player?.pause(); playing = false }
            }.buttonStyle(ActionStyle())
            Text(String(format:"低于 −60 dBFS  ·  片头 %.1f 秒  ·  片尾 %.1f 秒  ·  最长 %.1f 秒",quiet.head,quiet.tail,quiet.longest))
                .foregroundStyle(quiet.longest >= 3 ? warning : muted)
            HStack {
                Stepper("淡入 \(fades.start) 秒",value:$fades.start,in:0...10)
                Stepper("淡出 \(fades.end) 秒",value:$fades.end,in:0...10)
                Button(ui("重置","Reset","リセット")) { fades = Fades() }
            }
            Text("拖动波形定位。淡入淡出作用于试听和刻录副本，保留原始文件。").foregroundStyle(muted)
            if !error.isEmpty { Text(error).foregroundStyle(warning) }
            HStack {
                Button(ui("关闭","Close","閉じる")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if processing { ProgressView().controlSize(.small) }
                Button(ui("应用到音轨","Apply to track","トラックに適用")) { render(save:true) }.buttonStyle(ActionStyle(primary:true))
            }
        }.padding(24).frame(width:560).background(Titanium()).foregroundStyle(ink)
        .disabled(processing).interactiveDismissDisabled(processing)
        .onAppear { fades = song.fades }
        .onReceive(tick) { _ in
            if playing,let player {
                position = player.currentTime
                if !player.isPlaying { playing = false; position = 0 }
            }
        }.onDisappear { player?.stop(); clean() }
    }
    func clean() {
        if let url = preview?.mix { try? FileManager.default.removeItem(at:url) }
        preview = nil
    }
    func listen(_ url: URL) {
        player?.stop()
        do {
            let audio = try AVAudioPlayer(contentsOf:url)
            player = audio
            audio.currentTime = position
            playing = audio.play()
        } catch { self.error = error.localizedDescription }
    }
    func render(save: Bool) {
        player?.stop()
        playing = false
        processing = true
        clean()
        let original = song, effect = fades
        Task { @MainActor in
            defer { processing = false }
            do {
                let updated = try await Task.detached {
                    var s = original
                    s.fades = effect
                    return try s.adjusted(s.gain,in:s.master.deletingLastPathComponent())
                }.value
                preview = updated
                if save {
                    guard let i = studio.songs.firstIndex(of:original) else { throw Problem("音轨已变化。") }
                    studio.songs[i] = updated
                    preview = nil
                    if let old = original.mix { try? FileManager.default.removeItem(at:old) }
                    dismiss()
                } else { listen(updated.wav) }
            } catch { self.error = error.localizedDescription }
        }
    }
}
