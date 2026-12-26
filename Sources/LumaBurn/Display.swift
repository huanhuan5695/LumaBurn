import SwiftUI

// Segment geometry stays crisp at Retina resolution and scales for long playlists.
struct SegmentTime: View {
    let text: String
    var body: some View {
        Canvas { ctx, size in
            let masks = [0x3f,0x06,0x5b,0x4f,0x66,0x6d,0x7d,0x07,0x7f,0x6f]
            let width = Double(text.count - 1) * 34 + 12
            let scale = min(size.width/width, size.height/54)
            ctx.translateBy(x: 0, y: (size.height-54*scale)/2)
            ctx.scaleBy(x: scale,y: scale)
            let points = [CGPoint(x:3,y:0),CGPoint(x:20,y:0),CGPoint(x:22.5,y:2.5),CGPoint(x:20,y:5),CGPoint(x:3,y:5),CGPoint(x:0.5,y:2.5)]
            var segment = Path()
            segment.addLines(points)
            segment.closeSubpath()
            let anchors: [(Double,Double,Bool)] = [(2,0,false),(28,2,true),(28,26,true),(2,48,false),(5,26,true),(5,2,true),(2,24,false)]
            for char in text {
                if let digit = char.wholeNumberValue {
                    for (i, anchor) in anchors.enumerated() {
                        var c = ctx
                        c.translateBy(x: anchor.0, y: anchor.1)
                        if anchor.2 { c.rotate(by: .degrees(90)) }
                        let lit = (masks[digit] & (1 << i)) != 0
                        c.fill(segment,with: .color(lit ? Color(rgb: 0x96eaff) : accent.opacity(0.075)))
                    }
                    ctx.translateBy(x: 34, y: 0)
                } else {
                    for y in [14,34] {
                        ctx.fill(Path(roundedRect: CGRect(x:0,y:y,width:5,height:5),cornerRadius:1),with: .color(accent))
                    }
                    ctx.translateBy(x: 12,y:0)
                }
            }
        }
        .shadow(color: .cyan.opacity(0.36), radius: 4)
        .accessibilityElement().accessibilityLabel(text)
    }
}

struct LevelStrip: View {
    var fraction: Double
    var body: some View {
        Canvas { ctx, size in
            let step = size.width / 48
            let count = Int(ceil(min(1,max(0,fraction)) * 48))
            for i in 0..<48 {
                let path = Path(roundedRect: CGRect(x: CGFloat(i)*step,y:0,width:step-1.5,height:size.height), cornerRadius: 0.7)
                let color = fraction > 1 ? Color.orange : accent
                ctx.fill(path, with: .color(i < count ? color : accent.opacity(0.16)))
            }
        }.frame(height: 9).shadow(color: accent.opacity(0.24), radius: 3)
    }
}

struct DisplayGlass: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(rgb: 0x11364a), Color(rgb: 0x071823),Color(rgb: 0x030b10)],center: .center,startRadius: 0,endRadius: 220)
            Canvas { ctx, size in
                for y in stride(from: 0.0,to: size.height,by: 2.5) {
                    ctx.fill(Path(CGRect(x: 0,y: y,width: size.width,height: 0.65)),with: .color(.black.opacity(0.23)))
                }
                var sheen = Path()
                sheen.move(to: .zero)
                sheen.addLine(to: CGPoint(x:size.width, y:0))
                sheen.addLine(to: CGPoint(x:size.width, y:size.height*0.22))
                sheen.addQuadCurve(to: CGPoint(x:0,y:size.height*0.56),control: CGPoint(x:size.width*0.5,y:size.height*0.25))
                sheen.closeSubpath()
                ctx.fill(sheen,with:.linearGradient(Gradient(colors:[.white.opacity(0.12),.white.opacity(0.025)]), startPoint:.zero,endPoint:CGPoint(x:10,y:size.height*0.54)))
            }
            RoundedRectangle(cornerRadius: 7).fill(.clear.shadow(.inner(color: .black.opacity(0.95),radius: 6, y: 3)))
        }.allowsHitTesting(false)
    }
}

// The marker uses a continuous position, not the rounded number of lit LEDs.
private struct SafetyStrip: View {
    let guide: CapacityGuide
    var body: some View {
        Canvas { context, size in
            let step = size.width / 48
            let line = size.width * guide.lineFraction
            let fill = size.width * min(1, guide.fraction)
            let lit = guide.state == .over ? Color(rgb: 0xff6e66) : accent
            for i in 0..<48 {
                let x = CGFloat(i) * step
                let w = step - 1.25
                let rail = Path(roundedRect: CGRect(x: x, y: 5, width: w, height: 9), cornerRadius: 0.7)
                var segment = context
                segment.clip(to: rail)
                segment.fill(rail, with: .color(accent.opacity(0.17)))
                if x < fill {
                    segment.fill(Path(CGRect(x:x, y:5, width:min(w, fill-x), height:9)), with: .color(lit))
                }
                if guide.state != .over && x + w > line {
                    segment.fill(Path(CGRect(x:line, y:5, width:size.width-line, height:9)), with: .color(warning.opacity(0.4)))
                    if fill > line {
                        segment.fill(Path(CGRect(x:line, y:5, width:fill-line, height:9)), with: .color(warning))
                    }
                }
            }
            let pin = min(size.width-1, max(1,line))
            context.fill(Path(CGRect(x:pin-1.8,y:4,width:3.6,height:12)), with:.color(.black))
            context.fill(Path(CGRect(x:pin-0.8,y:4,width:1.6,height:12)), with:.color(warning))
            var marker = Path()
            marker.addLines([CGPoint(x:pin-3.6,y:0), CGPoint(x:pin+3.6,y:0), CGPoint(x:pin,y:5)])
            marker.closeSubpath()
            context.fill(marker, with:.color(warning))
        }.frame(height: 16).accessibilityHidden(true)
    }
}

struct CapacityDisplay: View {
    @Bindable var studio: Studio
    @State private var showGuide = false

    var body: some View {
        let plan = studio.plan
        let guide = studio.capacityGuide
        let fraction = guide?.fraction ?? 0
        let digits = timecode(Double(plan.blocks)/75, roundUp:true)
        let signal = guide?.state == .over ? Color(rgb: 0xff8278) : guide?.state == .caution ? warning : accent
        VStack(spacing: 8) {
            HStack {
                Indicator(color: studio.simulated ? accent : guide == nil ? warning : .green)
                Text(studio.simulated ? ui("模拟盘片","Virtual CD","仮想 CD") : ui("实际盘片","Physical CD","実ディスク"))
                Spacer()
                Text("CD-DA  •  44.1 kHz / 16 BIT").font(.system(size: 11,weight:.medium, design:.monospaced)).lineLimit(1).minimumScaleFactor(0.9)
            }.font(.system(size: 12,weight: .medium)).foregroundStyle(accent)
            HStack {
                VStack(alignment:.leading,spacing: 7) {
                    SegmentTime(text: digits).frame(maxWidth: 180).frame(height: 55)
                    Text(ui("总时长（含曲间停顿）","Time with gaps","曲間を含む時間")).font(.system(size:12)).foregroundStyle(Color(rgb:0xa1c5d4))
                }
                Spacer(minLength: 2)
                ZStack {
                    Circle().stroke(accent.opacity(0.15),lineWidth: 3)
                    Circle().trim(from: 0,to: min(1,fraction)).stroke(signal, style: StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
                    DiscArt().padding(6)
                }.frame(width: 78,height: 78)
            }
            if let guide {
                Button { showGuide = true } label: {
                    VStack(spacing: 4) {
                        SafetyStrip(guide: guide)
                        HStack(spacing: 5) {
                            Text(ui("安全线 ","Reserve ","目安 ") + guide.limitText).foregroundStyle(warning)
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(warning)
                            Spacer(minLength: 2)
                            Text(guide.distanceText).foregroundStyle(signal)
                        }.font(.system(size: 12, weight: .semibold))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(studio.busy)
                    .help("调整预留时间，查看曲目和停顿占用")
                    .popover(isPresented: $showGuide, arrowEdge: .leading) {
                        if let current = studio.capacityGuide { guideDetails(current) }
                    }
                let left = guide.capacity - guide.used
                HStack {
                    Text((left >= 0 ? ui("剩余  ","Free  ","残り  ") : ui("超出  ","Over  ","超過  ")) + CapacityGuide.clock(abs(left)))
                        .foregroundStyle(left >= 0 ? ink : signal)
                    Spacer()
                    Text(ui("共  ","Total  ","合計  ") + CapacityGuide.clock(guide.capacity))
                }
                HStack {
                    Text(ui("占用  ","Used  ","使用  ") + storage(plan.audioBytes))
                    Spacer()
                    Text(ui("共  ","Total  ","合計  ") + storage(plan.capacityBytes))
                }
            } else {
                LevelStrip(fraction: 0)
                Text(ui("等待可用的空白 CD-R","Insert a blank CD-R","空の CD-R を挿入してください")).frame(maxWidth:.infinity,alignment:.leading).frame(height: 60)
            }
        }.font(.system(size: 13,weight: .medium)).monospacedDigit().foregroundStyle(Color(rgb:0xbddce9))
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal, 17).padding(.vertical, 13)
            .background(DisplayGlass()).clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(5).background(vertical([0x07090b,0x101418,0x33373c])).bezel(10)
    }

    private func guideDetails(_ guide: CapacityGuide) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("刻录安全线", systemImage: "gauge.with.dots.needle.67percent").font(.headline)
            LabeledContent(studio.simulated ? "模拟盘片时长" : "当前 CD-R 可写时长", value: CapacityGuide.clock(guide.capacity))
            LabeledContent("音轨（含扇区补齐）", value: CapacityGuide.clock(guide.songBlocks))
            LabeledContent("曲间停顿合计", value: CapacityGuide.clock(guide.pauseBlocks))
            Divider()
            Picker(ui("预留时间","Margin","余裕"), selection: $studio.reserveMinutes) {
                ForEach(CapacityGuide.options, id: \.self) { Text("\($0) 分").tag($0) }
            }.pickerStyle(.segmented)
            HStack {
                Text(ui("安全线 ","Reserve ","目安 ") + guide.limitText)
                Spacer()
                Text(guide.distanceText)
            }.foregroundStyle(guide.state == .within ? accent : warning)
            if let i = guide.firstBeyondLine {
                Text("第 \(i+1) 轨 · " + studio.plan.songs[i].displayName)
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(ink)
            }
            Text(guide.advice).fixedSize(horizontal:false, vertical:true)
            Text("安全线用于预留容量，不能预测音质。盘片、写入状况和播放器都会影响读盘。接近上限时，建议刻后完整回读，并在车机上试听最后一首。")
                .font(.callout).foregroundStyle(muted).fixedSize(horizontal:false, vertical:true)
        }.lineLimit(nil).monospacedDigit().frame(width: 320).padding(19).foregroundStyle(ink).background(paper)
    }
}
