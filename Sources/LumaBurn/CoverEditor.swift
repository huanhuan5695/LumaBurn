import SwiftUI
import PDFKit

enum CoverStyle: String, CaseIterable {
    case ocean = "午夜蓝", sunset = "落日橙", mono = "黑胶", paper = "象牙白"
    var color: NSColor {
        switch self {
        case .ocean: .init(srgbRed:0.025,green:0.16,blue:0.26,alpha:1)
        case .sunset: .init(srgbRed:0.75,green:0.21,blue:0.08,alpha:1)
        case .mono: .init(white:0.08,alpha:1)
        case .paper: .init(srgbRed:0.98,green:0.95,blue:0.85,alpha:1)
        }
    }
}

@MainActor enum CoverPDF {
    static func make(album: Album, volumes: [[Song]], style: CoverStyle, photo: NSImage?) throws -> Data {
        let data = NSMutableData()
        let mm = 72.0/25.4
        var page = CGRect(x:0,y:0,width:210*mm,height:297*mm)
        guard let consumer = CGDataConsumer(data:data), let ctx = CGContext(consumer:consumer,mediaBox:&page,nil) else {
            throw Problem("无法创建 PDF。")
        }
        let fg: NSColor = style == .paper ? .black : .white
        let name = album.title.isEmpty ? "Mixtape" : album.title
        func text(_ str:String, x:CGFloat,y:CGFloat,w:CGFloat,size:CGFloat, bold:Bool = false) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let font = NSFont.systemFont(ofSize:size,weight:bold ? .bold : .regular)
            (str as NSString).draw(in:CGRect(x:x,y:y,width:w,height:size*1.45),
                withAttributes:[.font:font,.foregroundColor:fg,.paragraphStyle:paragraph])
        }
        for (i, tracks) in volumes.enumerated() {
            let disc = String(format:"DISC %02d / %02d",i+1,volumes.count)
            for start in stride(from:0,to:tracks.count,by:20) {
                ctx.beginPDFPage(nil)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:false)
                let front = CGRect(x:45*mm,y:161*mm,width:120*mm,height:120*mm)
                let back = CGRect(x:30*mm,y:22*mm,width:150*mm,height:118*mm)
                style.color.setFill(); front.fill(); back.fill()
                let art = CGRect(x:front.minX,y:front.minY+93,width:front.width,height:front.height-93)
                if let photo, photo.size.width>0,photo.size.height>0 {
                    let factor = min(photo.size.width/art.width,photo.size.height/art.height)
                    let crop = CGRect(x:(photo.size.width-art.width*factor)/2,y:(photo.size.height-art.height*factor)/2,width:art.width*factor,height:art.height*factor)
                    photo.draw(in:art,from:crop,operation:.sourceOver,fraction:1)
                } else {
                    ctx.saveGState()
                    ctx.clip(to:art)
                    for k in 0..<74 {
                        let r = CGFloat(38+k*2)
                        ctx.setStrokeColor(fg.withAlphaComponent(0.12+Double(k%13)*0.04).cgColor)
                        ctx.setLineWidth(k%13 == 0 ? 2 : 0.65)
                        ctx.strokeEllipse(in:CGRect(x:front.midX-r+47,y:art.midY-r-8,width:r*2,height:r*2))
                    }
                    ctx.restoreGState()
                }
                text(disc,x:front.minX+18,y:front.minY+63,w:300,size:9)
                text(name,x:front.minX+18,y:front.minY+23,w:305,size:23,bold:true)
                text(album.artist,x:front.minX+18,y:front.minY+8,w:305,size:11)
                for x in [back.minX,back.maxX-6*mm] {
                    ctx.saveGState()
                    ctx.translateBy(x:x+1,y:back.minY+10)
                    ctx.rotate(by:.pi/2)
                    text(name+"    /    "+disc,x:0,y:-14,w:back.height-20,size:9,bold:true)
                    ctx.restoreGState()
                }
                for x in [back.minX+6*mm,back.maxX-6*mm] {
                    ctx.setFillColor(fg.withAlphaComponent(0.5).cgColor)
                    ctx.fill(CGRect(x:x,y:back.minY,width:0.5,height:back.height))
                }
                text(name,x:back.minX+30,y:back.maxY-34,w:255,size:14,bold:true)
                text(disc,x:back.maxX-112,y:back.maxY-31,w:90,size:10)
                for index in start..<min(start+20,tracks.count) {
                    let track = tracks[index], y = back.maxY-55-CGFloat(index-start)*13.4
                    text(String(format:"%02d   ",index+1)+track.displayName,x:back.minX+30,y:y,w:319,size:9)
                    text(timecode(track.seconds),x:back.maxX-65,y:y,w:40,size:9)
                }
                text("LUMABURN    /    "+String(start/20+1)+" – "+String((tracks.count+19)/20),x:back.minX+30,y:back.minY+7,w:220,size:7)
                NSGraphicsContext.restoreGraphicsState()
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        return data as Data
    }
}

struct CoverPreview: View {
    let data: Data
    var body: some View {
        ScrollView {
            if let doc = PDFDocument(data:data) {
                LazyVStack(spacing:10) {
                    ForEach(0..<doc.pageCount,id: \.self) { i in
                        if let page = doc.page(at:i) {
                            Image(nsImage:page.thumbnail(of: NSSize(width:690,height:980),for:.mediaBox))
                                .resizable().scaledToFit()
                        }
                    }
                }
            }
        }.background(paper)
    }
}

struct CoverEditor: View {
    let studio: Studio
    @Environment(\.dismiss) var dismiss
    @State var style = CoverStyle.ocean
    @State var photo: NSImage?
    @State var data = Data()
    @State var error = ""
    var body: some View {
        HStack(spacing:20) {
            CoverPreview(data:data).frame(width:345,height:490)
            VStack(alignment:.leading,spacing:16) {
                Text(ui("专辑封套","Disc artwork","ジャケット")).font(.title.bold())
                Text("在「专辑」中编辑标题与歌手。分盘后自动标注盘号，每 20 首增加一页。").foregroundStyle(muted)
                Picker(ui("风格","Style","スタイル"),selection:$style) { ForEach(CoverStyle.allCases,id:\.self) { Text($0.rawValue) } }
                    .onChange(of:style) { render() }
                Button(ui("选择照片…","Add photo…","写真を選択…")) {
                    let chooser = NSOpenPanel()
                    chooser.allowedContentTypes = [.image]
                    if chooser.runModal() == .OK, let url = chooser.url { photo = NSImage(contentsOf:url); render() }
                }.buttonStyle(ActionStyle())
                if photo != nil { Button(ui("移除照片","Remove photo","写真を削除")) { photo = nil; render() } }
                Text("A4 纸 · 按 100% 原尺寸打印\n正面 120 × 120 mm\n背面 150 × 118 mm（含侧边）").foregroundStyle(muted)
                Spacer()
                if !error.isEmpty { Text(error).foregroundStyle(warning) }
                HStack {
                    Button(ui("关闭","Close","閉じる")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(ui("导出 PDF…","Save PDF…","PDF 保存…")) {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.pdf]
                        panel.nameFieldStringValue = "LumaBurn.pdf"
                        if panel.runModal() == .OK,let url = panel.url {
                            do { try data.write(to:url,options:.atomic); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.buttonStyle(ActionStyle(primary:true)).disabled(data.isEmpty)
                }
            }.frame(width:213)
        }.padding(22).background(Titanium()).foregroundStyle(ink).onAppear { render() }
    }
    func render() {
        let volumes = studio.discs.isEmpty ? [studio.songs] : studio.discs.map { Array(studio.songs[$0]) }
        do { data = try CoverPDF.make(album:studio.album,volumes:volumes,style:style,photo:photo) }
        catch { data = Data(); self.error = error.localizedDescription }
    }
}
