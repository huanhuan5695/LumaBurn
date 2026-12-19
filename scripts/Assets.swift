import Foundation
import AppKit
import AVFoundation

let resources = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory: true)
let icon = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
for base in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
        let shape = NSBezierPath(roundedRect: NSRect(x: 94,y: 94,width: 836,height: 836),xRadius: 190,yRadius: 190)
        NSGradient(colors: [NSColor(white: 0.92, alpha: 1), .darkGray, .black, .lightGray])!.draw(in: shape, angle: -88)
        let plate = NSBezierPath(roundedRect: NSRect(x: 110,y: 110,width: 804,height: 804),xRadius: 176,yRadius: 176)
        NSGradient(colors: [NSColor(white: 0.37, alpha: 1), NSColor(white: 0.12, alpha: 1), NSColor(white: 0.04, alpha: 1)])!.draw(in: plate, angle: -90)
        let ring = NSBezierPath(ovalIn: NSRect(x: 169,y: 169,width: 686,height: 686))
        NSGradient(colors: [.black, NSColor(white: 0.28, alpha: 1)])!.draw(in: ring, angle: -90)
        NSColor(red: 0.39,green: 0.82,blue: 1,alpha: 1).setStroke()
        let gauge = NSBezierPath()
        gauge.appendArc(withCenter: NSPoint(x: 512,y: 512), radius: 338, startAngle: 90, endAngle: -30, clockwise: true)
        gauge.lineWidth = 14
        gauge.stroke()
        ctx.translateBy(x: 512, y: 512)
        for i in 0..<720 {
            let angle = Double(i) * .pi / 360
            let diffraction = pow(abs(cos(angle + 0.62)), 18)
            let tint = NSColor(hue: 0.52 + 0.45 * sin(4*angle + 2.5), saturation: 0.055 + 0.30 * diffraction, brightness: 0.78 + 0.19 * sin(6*angle), alpha: 1)
            tint.setStroke()
            ctx.setLineWidth(4)
            ctx.move(to: CGPoint(x: 100*cos(angle),y: 100*sin(angle)))
            ctx.addLine(to: CGPoint(x: 311*cos(angle),y: 311*sin(angle)))
            ctx.strokePath()
        }
        NSColor.white.setStroke()
        for r in [103, 128, 285, 310] {
            let path = NSBezierPath(ovalIn: NSRect(x: -r,y: -r,width: r*2,height: r*2))
            path.lineWidth = 5
            path.stroke()
        }
        let hub = NSBezierPath(ovalIn: NSRect(x: -92,y: -92,width: 184,height: 184))
        NSGradient(colors: [.white, .darkGray, .lightGray])!.draw(in: hub, angle: -75)
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: -46,y: -46,width: 92,height: 92)).fill()
        let file = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: icon.appendingPathComponent(file))
        NSGraphicsContext.current = nil
    }
}

// Short original arpeggios for the offline demo, with distinct left/right voicings.
let titles = ["01  晨雾", "02  海岸公路", "03  蓝调时刻", "04  星河夜航"]
let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16,sampleRate: 44100,channels: 2,interleaved: true)!
for (index,title) in titles.enumerated() {
    let url = resources.appendingPathComponent("Samples/" + title + ".wav")
    let writer = try AVAudioFile(forWriting: url, settings: fmt.settings,commonFormat: .pcmFormatInt16,interleaved: true)
    let length = (18 + index * 4) * 44100
    let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: UInt32(length))!
    buffer.frameLength = buffer.frameCapacity
    let samples = buffer.int16ChannelData![0]
    let steps = [0,7,12,16,19,16,12,7, 5,12,17,21,24,21,17,12, -3,4,9,12,16,12,9,4, 2,9,14,17,21,17,14,9]
    let step = 0.28 + Double(index) * 0.045
    for frame in 0..<length {
        let time = Double(frame)/44100
        let beat = Int(time / step)
        var left = 0.0, right = 0.0
        for prev in 0...min(beat,4) {
            let j = beat - prev
            let t = time - Double(j)*step
            let note = steps[(j + index * 8) % steps.count] + [0,2,-3,5][index]
            let f = 164.8138 * pow(2,Double(note)/12)
            let phase = 2 * Double.pi * f * t
            let amp = min(1,t*80) * exp(-3.4*t)
            let tone = amp * (sin(phase) + 0.18*sin(2*phase) + 0.08*sin(3*phase))
            left += tone * (j % 2 == 0 ? 1 : 0.58)
            right += tone * (j % 2 == 0 ? 0.58 : 1)
        }
        let gain = 7600 * min(1,Double(length-frame)/66000)
        samples[frame*2] = Int16(clamping: Int(left*gain))
        samples[frame*2+1] = Int16(clamping: Int(right*gain))
    }
    try writer.write(from: buffer)
}

func chunk(_ type: String, _ payload: Data) -> Data {
    var len = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of:&len) { Data($0) } + payload
}
var icons = Data()
for (tag, size) in [("icp4","16x16"),("icp5","32x32"),("icp6","32x32@2x"),("ic07","128x128"),("ic08","256x256"),("ic09","512x512"),("ic10","512x512@2x"),("ic11","16x16@2x"),("ic12","32x32@2x"),("ic13","128x128@2x"),("ic14","256x256@2x")] {
    icons += chunk(tag, try Data(contentsOf: icon.appendingPathComponent("icon_\(size).png")))
}
try chunk("icns",icons).write(to:resources.appendingPathComponent("AppIcon.icns"))
