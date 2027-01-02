import SwiftUI
import CoreGraphics

nonisolated enum Metrics {
    static let wing: CGFloat = 58
    static let openWidth: CGFloat = 392
    static let openHeight: CGFloat = 232
    static let antigravityMultiOpenHeight: CGFloat = 268
    static let compactOpenHeight: CGFloat = 166
    static let closedFlare: CGFloat = 6
    static let openFlare: CGFloat = 14
}

enum Night {
    static let black = Color(red: 8/255, green: 9/255, blue: 12/255)
    static let slate = Color(red: 15/255, green: 18/255, blue: 24/255)
    static let blue = Color(red: 31/255, green: 63/255, blue: 1)
    static let sky = Color(red: 71/255, green: 198/255, blue: 1)
    static let ice = Color(red: 217/255, green: 251/255, blue: 1)
}

/// The notch outline: inward curves at the top, rounded corners at the bottom.
struct NotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare, y: r.minY + flare),
                       control: CGPoint(x: r.minX + flare, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + flare, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: r.minX + flare + radius, y: r.maxY),
                       control: CGPoint(x: r.minX + flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - flare, y: r.maxY - radius),
                       control: CGPoint(x: r.maxX - flare, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - flare, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.maxX - flare, y: r.minY))
        p.closeSubpath()
        return p
    }
}

private nonisolated enum HalftoneTexture {
    static let pitch: CGFloat = 4.6
    static let levels = 48
    static let scale: CGFloat = 2
    static let image: CGImage? = render()

    private static func render() -> CGImage? {
        let width = Metrics.openWidth + Metrics.openFlare * 2
        let height = max(Metrics.openHeight, Metrics.antigravityMultiOpenHeight)
        let pixelW = Int(width * scale)
        let pixelH = Int(height * scale)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelW,
                  height: pixelH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        // Flip to top-left origin so coordinates match SwiftUI Canvas geometry.
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scale, y: -scale)

        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let cells = (0...levels).map { _ in CGMutablePath() }
        let dots = (0...levels).map { _ in CGMutablePath() }
        let row = pitch / 2
        let h = pitch / 2 + 0.25   // slight overlap hides seams

        for r in 0...Int(height / row) + 1 {
            for k in 0...Int(width / pitch) + 1 {
                let y = CGFloat(r) * row
                let odd = r % 2 == 1

                // Colour cell
                let x = CGFloat(k) * pitch + (odd ? row : 0)
                let l = light(x / width, y / height)
                let i = Int(l * CGFloat(levels))
                cells[i].move(to: CGPoint(x: x - h, y: y))
                cells[i].addLine(to: CGPoint(x: x, y: y - h))
                cells[i].addLine(to: CGPoint(x: x + h, y: y))
                cells[i].addLine(to: CGPoint(x: x, y: y + h))
                cells[i].closeSubpath()

                // Dark dot: smaller where the wave is brighter
                let dx = CGFloat(k) * pitch + (odd ? 0 : row)
                let dl = light(dx / width, y / height)
                let radius = pitch * (0.34 - 0.12 * dl)
                dots[Int(dl * CGFloat(levels))].addEllipse(in: CGRect(
                    x: dx - radius, y: y - radius,
                    width: radius * 2, height: radius * 2))
            }
        }

        for i in 0...levels {
            let color = shade(CGFloat(i) / CGFloat(levels))
            ctx.setFillColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
            ctx.addPath(cells[i])
            ctx.fillPath()
        }
        for i in 0...levels {
            let color = shade(CGFloat(i) / CGFloat(levels) * 0.22)
            ctx.setFillColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
            ctx.addPath(dots[i])
            ctx.fillPath()
        }

        return ctx.makeImage()
    }

    /// Brightness (0...1) at a normalised point.
    private static func light(_ u: CGFloat, _ v: CGFloat) -> CGFloat {
        func band(_ center: CGFloat, _ width: CGFloat, _ strength: CGFloat) -> CGFloat {
            let d = (v - center) / width
            return strength * exp(-d * d)
        }
        func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
            let t = min(max((x - a) / (b - a), 0), 1)
            return t * t * (3 - 2 * t)
        }

        let main = 0.68 - 0.11 * sin(u * 6.0 + 0.5)
        let rising = 1.00 - 0.74 * smooth(0.40, 1.05, u) + 0.03 * sin(u * 9)
        let lower = 0.90 + 0.05 * sin(u * 6 + 2.5)

        var l = 0.10
            + band(main, 0.105, 0.60)
            + band(main, 0.26, 0.25)
            + band(rising, 0.09, 0.50 * smooth(0.3, 0.8, u))
            + band(lower, 0.10, 0.35)

        let right = smooth(0.55, 1.0, u)
        l *= smooth(0.10 - 0.08 * right, 0.46 - 0.22 * right, v)
        l *= 1 - 0.55 * smooth(0.80, 0.97, v)
        return min(l, 1)
    }

    private static func shade(_ l: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let stops: [(at: CGFloat, r: CGFloat, g: CGFloat, b: CGFloat)] = [
            (0.00, 0, 0, 0),
            (0.20, 11, 19, 40),
            (0.42, 30, 58, 112),
            (0.65, 74, 134, 196),
            (0.85, 134, 200, 236),
            (1.00, 178, 226, 248)
        ]
        let j = stops.firstIndex { $0.at >= l } ?? stops.count - 1
        let b = stops[max(j, 1)], a = stops[max(j, 1) - 1]
        let t = (l - a.at) / (b.at - a.at)
        return (
            (a.r + (b.r - a.r) * t) / 255,
            (a.g + (b.g - a.g) * t) / 255,
            (a.b + (b.b - a.b) * t) / 255
        )
    }
}

struct NotchHalftoneBackground: View {
    nonisolated static func prewarm() {
        _ = HalftoneTexture.image
    }

    var body: some View {
        Group {
            if let texture = HalftoneTexture.image {
                Image(decorative: texture, scale: HalftoneTexture.scale)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.black
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LimitRing: View {
    let remaining: Int
    let diameter: CGFloat
    let lineWidth: CGFloat
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LinearGradient(colors: [Night.blue, Night.sky, Night.ice, Night.sky, Night.blue],
                       startPoint: .leading, endPoint: .trailing)
        .frame(width: diameter * 2, height: diameter)
        .offset(x: hovered ? -diameter : 0)
        .animation(reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.5), value: hovered)
        .frame(width: diameter, alignment: .leading)
        .mask {
            Circle().inset(by: lineWidth / 2)
                .trim(from: 0, to: CGFloat(remaining) / 100)
                .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .background(Circle().strokeBorder(Night.sky.opacity(0.16), lineWidth: lineWidth))
        .background(Night.black.opacity(0.82), in: Circle())
        .contentShape(Circle())
        .onHover { hovered = $0 }
    }
}

struct LimitWindowRow: View {
    let remaining: Int
    let title: String
    let resetText: String
    let diameter: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                LimitRing(remaining: remaining, diameter: diameter, lineWidth: 5)
                VStack(spacing: 0) {
                    Text("\(remaining)%")
                        .font(.system(size: diameter > 54 ? 16 : 12, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("left").font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
                }
                .allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(resetText)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PixelAvatar: View {
    let seedKey: String
    let imageURL: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: imageURL?.scheme == "https" ? imageURL : nil) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            // A stable, symmetric pixel portrait for accounts without a photo.
            let seed = seedKey.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) }
            let color = Color(hue: 0.50 + Double(seed % 160) / 1000, saturation: 0.52, brightness: 1)
            Canvas { context, bounds in
                let unit = bounds.width / 9
                for row in 0..<5 {
                    for col in 0..<5 {
                        let bit = row * 3 + min(col, 4 - col)
                        guard seed & (1 << bit) != 0 || (row == 2 && col == 2) else { continue }
                        let rect = CGRect(x: CGFloat(col + 2) * unit, y: CGFloat(row + 2) * unit,
                                          width: unit, height: unit)
                        context.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
            }
            .background(color.opacity(0.18)).background(Night.slate)
        }
        .id(seedKey)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct CodexMark: View {
    var size: CGFloat = 18

    var body: some View {
        Image("CodexMark")
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
            .foregroundStyle(.white)
            .accessibilityLabel("Codex")
    }
}

struct AntigravityMark: View {
    var size: CGFloat = 17

    var body: some View {
        Image("AntigravityMark")
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
            .foregroundStyle(.white)
            .accessibilityLabel("Antigravity")
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    init(_ symbol: String, _ help: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .help(help)
    }
}
