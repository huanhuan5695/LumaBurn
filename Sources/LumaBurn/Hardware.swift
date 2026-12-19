import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

let ink = Color(rgb: 0xf3f6fa)
let muted = Color(rgb: 0xb0bac5)
let accent = Color(rgb: 0x75d8ff)
let paper = Color(rgb: 0x15181c)
let warning = Color(rgb: 0xffae68)
let silver = LinearGradient(colors: [Color(rgb: 0xffffff), Color(rgb: 0xd4dae0), Color(rgb: 0x949ea9), Color(rgb: 0xe2e7ec)], startPoint: .top, endPoint: .bottom)

func vertical(_ values: [Int]) -> LinearGradient {
    LinearGradient(colors: values.map { Color(rgb: $0) }, startPoint: .top, endPoint: .bottom)
}

// A small deterministic brushed finish. Tile a single bitmap instead of
// generating random drawing commands each time the playback clock updates.
private let finish: NSImage = {
    let w = 512, h = 256
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
        bitsPerSample: 8, samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
        colorSpaceName: .deviceWhite, bytesPerRow: w, bitsPerPixel: 8),
        let data = bitmap.bitmapData else { return NSImage() }
    var seed: UInt32 = 42
    func noise() -> Int {
        seed = 1664525 &* seed &+ 1013904223
        return Int(seed >> 24) - 128
    }
    for y in 0..<h {
        let base = 128 + noise() / 3
        var streak = 0
        for x in 0..<w {
            streak = (streak * 15 + noise()) / 16
            data[y*w+x] = UInt8(clamping: base + streak * 2 + noise() / 4)
        }
    }
    let image = NSImage(size: NSSize(width: w/2, height: h/2))
    image.addRepresentation(bitmap)
    return image
}()

struct Titanium: View {
    var trim = false
    var body: some View {
        ZStack {
            if trim {
                vertical([0x575d65, 0x41474f, 0x353941, 0x272b30])
            } else {
                LinearGradient(colors: [Color(rgb: 0x30343a),Color(rgb: 0x40454c), Color(rgb: 0x2b2e34),Color(rgb: 0x363a40)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Image(nsImage: finish).resizable(resizingMode: .tile).opacity(0.12).blendMode(.overlay)
            LinearGradient(colors: [.white.opacity(0.055),.clear,.black.opacity(0.16)], startPoint: .top, endPoint: .bottom)
        }.compositingGroup().allowsHitTesting(false)
    }
}

struct Seam: View {
    var body: some View {
        VStack(spacing: 0) {
            Color.black.opacity(0.75).frame(height: 1)
            Color.white.opacity(0.105).frame(height: 1)
        }.accessibilityHidden(true)
    }
}

struct Indicator: View {
    let color: Color
    var body: some View {
        Circle().fill(RadialGradient(colors: [.white, color, color.opacity(0.5)], center: .center, startRadius: 0, endRadius: 5))
            .frame(width: 7, height: 7).shadow(color: color, radius: 4)
            .overlay(Circle().stroke(.black.opacity(0.8),lineWidth: 1).padding(-1))
            .accessibilityHidden(true)
    }
}

extension View {
    func bezel(_ radius: CGFloat = 9) -> some View {
        let rim = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return clipShape(rim)
            .overlay(rim.strokeBorder(.black.opacity(0.85), lineWidth: 1).allowsHitTesting(false))
            .padding(1)
            .background(vertical([0x111316,0x25282e,0x727781]),in: RoundedRectangle(cornerRadius: radius+1))
    }

    func stamped() -> some View {
        shadow(color: .black.opacity(0.9), radius: 0.5, y: 1)
    }
}

struct Vent: View {
    var body: some View {
        Canvas { ctx, size in
            for y in 0..<4 {
                for x in 0..<Int(size.width / 6) {
                    let rect = CGRect(x: Double(x*6 + (y%2)*3), y: Double(y*5), width: 3, height: 3)
                    ctx.fill(Path(ellipseIn: rect.offsetBy(dx: 0, dy: 1)), with: .color(.white.opacity(0.19)))
                    ctx.fill(Path(ellipseIn: rect), with: .color(.black.opacity(0.86)))
                }
            }
        }.frame(height: 20).accessibilityHidden(true)
    }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var large = false
    var burn = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: large ? 9 : 6, style: .continuous)
        let colors = burn ? [0xffc46c,0xf18425,0xd4580a,0xf47611] :
            (primary ? [0x64b7ff,0x3485d5,0x125aa9,0x207ad2] : [0x737a83,0x515862,0x343a43,0x434951])
        let face = down ? [0x191d24,0x333940,0x30363d,0x25292e] : colors
        configuration.label
            .font(.system(size: large ? 16 : 13, weight: .semibold))
            .foregroundStyle(.white).stamped()
            .padding(.horizontal, large ? 18 : 13)
            .frame(maxWidth: large ? .infinity : nil).frame(height: large ? 46 : 30)
            .background(LinearGradient(stops: [
                .init(color: Color(rgb: face[0]), location: 0),
                .init(color: Color(rgb: face[1]), location: 0.48),
                .init(color: Color(rgb: face[2]), location: 0.5),
                .init(color: Color(rgb: face[3]), location: 1)
            ], startPoint: .top, endPoint: .bottom),in: shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(down ? 0.04 : 0.5), .white.opacity(0.06)], startPoint:.top, endPoint:.bottom)))
            .overlay(shape.stroke(.black.opacity(0.9), lineWidth: 1).padding(-0.5))
            .shadow(color: .black.opacity(0.75),radius: down ? 0 : 1.5,y: down ? 0 : 1.5)
            .offset(y: down ? 1 : 0)
            .saturation(enabled ? 1 : 0.22).opacity(enabled ? 1 : 0.54)
            .contentShape(shape)
    }
}

struct TransportStyle: ButtonStyle {
    var size: CGFloat
    var active = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        configuration.label
            .font(.system(size: size * 0.37,weight: .bold))
            .foregroundStyle(Color(rgb: 0x19232c))
            .shadow(color: .white.opacity(0.72), radius: 0.5, y: 1)
            .frame(width: size, height: size)
            .background {
                Circle().fill(AngularGradient(colors: [0x838b94,0xedf0f3,0xabb1b6,0x777f89,0xd3d8df,0xffffff,0x9ba2a9,0x69717b,0xcdd1d6,0x838b94].map { Color(rgb:$0) }, center: .center))
                Circle().fill(LinearGradient(colors: [.white.opacity(0.55),.clear,.black.opacity(0.15)],startPoint: .top,endPoint: .bottom))
                Circle().strokeBorder(silver, lineWidth: 1.5)
            }
            .brightness(down ? -0.16 : 0)
            .scaleEffect(down ? 0.95 : 1)
            .padding(3)
            .background(.black.gradient,in: Circle())
            .overlay(Circle().strokeBorder(active ? accent : Color.white.opacity(0.22),lineWidth: 1))
            .shadow(color: active ? accent.opacity(0.55) : .black.opacity(0.45), radius: active ? 5 : 1, y: 1)
            .opacity(enabled ? 1 : 0.55).contentShape(Circle())
    }
}

struct DiscArt: View {
    private let spectrum = [0x929ca6,0xf1f5fc,0xc1cdda,0x7a828b,0x566173,0x9cbfdd,0xabeae4,0xffecae,0xffb7b0,0xcbaccb,0x979eb0,0xe3eaf2,0xf8fafc,0xb5bfc9,0x606d80,0x798197,0xb3a5ce,0xf8bbc4,0xffeacc,0xb0e4db,0x93b3d2,0x6c7789,0xb1bbc7,0xf4f5f6,0x929ca6]
    var body: some View {
        GeometryReader { geo in
            let d = geo.size.width
            ZStack {
                Circle().fill(AngularGradient(colors: spectrum.map { Color(rgb: $0) }, center: .center, angle: .degrees(-77)))
                Circle().fill(RadialGradient(stops: [
                    .init(color: .black.opacity(0.3), location: 0.22),
                    .init(color: .white.opacity(0.17), location: 0.36),
                    .init(color: .clear, location: 0.88),
                    .init(color: .white.opacity(0.33), location: 0.96),
                    .init(color: .black.opacity(0.34), location: 1)
                ], center: .center, startRadius: 0,endRadius: d/2))
                Canvas { ctx, size in
                    let bounds = CGRect(origin: .zero, size: size)
                    for i in 0..<68 {
                        let inset = size.width * (0.021 + CGFloat(i) * 0.0047)
                        ctx.stroke(Path(ellipseIn: bounds.insetBy(dx: inset,dy: inset)),with: .color(i % 3 == 0 ? .black.opacity(0.09) : .white.opacity(0.18)),lineWidth: 0.45)
                    }
                }
                Circle().strokeBorder(silver,lineWidth: 1.3)
                Circle().stroke(.white.opacity(0.64),lineWidth: 1).padding(d * 0.022)
                Circle().fill(.black.opacity(0.3)).frame(width: d * 0.31)
                Circle().stroke(silver,lineWidth: d * 0.012).frame(width: d * 0.32)
                Circle().fill(silver).frame(width: d * 0.244)
                Circle().stroke(.black.opacity(0.4),lineWidth: 1).frame(width: d * 0.22)
                Circle().fill(vertical([0x020508,0x24292f])).frame(width: d * 0.142)
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 0.8))
            }.compositingGroup().shadow(color: .black.opacity(0.7),radius: d * 0.04, y: d * 0.03)
        }.aspectRatio(1,contentMode: .fit).accessibilityHidden(true)
    }
}
