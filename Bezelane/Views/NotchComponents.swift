import SwiftUI

enum Metrics {
    static let wing: CGFloat = 58
    static let openWidth: CGFloat = 392
    static let openHeight: CGFloat = 232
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

struct NotchHalftoneBackground: View {
    private let pitch: CGFloat = 4.6
    private let levels = 48

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: true) { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            guard size.width > 0, size.height > 0 else { return }

            var cells = Array(repeating: Path(), count: levels + 1)
            var dots = Array(repeating: Path(), count: levels + 1)
            let row = pitch / 2
            let h = pitch / 2 + 0.25   // slight overlap hides seams

            for r in 0...Int(size.height / row) + 1 {
                for k in 0...Int(size.width / pitch) + 1 {
                    let y = CGFloat(r) * row
                    let odd = r % 2 == 1

                    // Colour cell
                    let x = CGFloat(k) * pitch + (odd ? row : 0)
                    let l = light(x / size.width, y / size.height)
                    let i = Int(l * CGFloat(levels))
                    cells[i].move(to: CGPoint(x: x - h, y: y))
                    cells[i].addLine(to: CGPoint(x: x, y: y - h))
                    cells[i].addLine(to: CGPoint(x: x + h, y: y))
                    cells[i].addLine(to: CGPoint(x: x, y: y + h))
                    cells[i].closeSubpath()

                    // Dark dot: smaller where the wave is brighter
                    let dx = CGFloat(k) * pitch + (odd ? 0 : row)
                    let dl = light(dx / size.width, y / size.height)
                    let radius = pitch * (0.34 - 0.12 * dl)
                    dots[Int(dl * CGFloat(levels))].addEllipse(in: CGRect(
                        x: dx - radius, y: y - radius,
                        width: radius * 2, height: radius * 2))
                }
            }

            for i in 0...levels {
                context.fill(cells[i], with: .color(shade(CGFloat(i) / CGFloat(levels))))
            }
            for i in 0...levels {
                context.fill(dots[i], with: .color(shade(CGFloat(i) / CGFloat(levels) * 0.22)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Brightness (0...1) at a normalised point.
    private func light(_ u: CGFloat, _ v: CGFloat) -> CGFloat {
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

    private func shade(_ l: CGFloat) -> Color {
        let stops: [(at: CGFloat, r: Double, g: Double, b: Double)] = [
            (0.00, 0, 0, 0),
            (0.20, 11, 19, 40),
            (0.42, 30, 58, 112),
            (0.65, 74, 134, 196),
            (0.85, 134, 200, 236),
            (1.00, 178, 226, 248)
        ]
        let j = stops.firstIndex { $0.at >= l } ?? stops.count - 1
        let b = stops[max(j, 1)], a = stops[max(j, 1) - 1]
        let t = Double((l - a.at) / (b.at - a.at))
        return Color(.sRGB,
                     red: (a.r + (b.r - a.r) * t) / 255,
                     green: (a.g + (b.g - a.g) * t) / 255,
                     blue: (a.b + (b.b - a.b) * t) / 255)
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

struct CodexMark: View {
    var body: some View {
        Image("CodexMark")
            .renderingMode(.template)
            .resizable()
            .frame(width: 18, height: 18)
            .foregroundStyle(.white)
            .accessibilityLabel("Codex")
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
