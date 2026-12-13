import SwiftUI

/// Rüssel, the little elephant mascot – drawn entirely with SwiftUI shapes.
struct ElephantView: View {
    enum Mood {
        case idle      // gentle trunk sway
        case loading   // energetic trunk wiggle
        case sleeping  // closed eyes, "Zzz"
        case confused  // tilted head, question mark
    }

    var mood: Mood = .idle
    var animated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let skin = Color(red: 0.60, green: 0.67, blue: 0.78)
    static let skinDark = Color(red: 0.47, green: 0.54, blue: 0.66)
    static let blush = Color(red: 0.96, green: 0.66, blue: 0.72)

    var body: some View {
        TimelineView(.animation(paused: !animated || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ElephantDrawing(mood: mood, wiggle: wiggle(at: t), bob: bob(at: t))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(Text("Rüssel, der kleine Elefant"))
    }

    private func wiggle(at t: TimeInterval) -> Double {
        guard animated, !reduceMotion else { return 0 }
        switch mood {
        case .idle: return sin(t * 1.4) * 0.35
        case .loading: return sin(t * 7)
        case .sleeping: return sin(t * 0.8) * 0.15
        case .confused: return sin(t * 2) * 0.25
        }
    }

    private func bob(at t: TimeInterval) -> Double {
        guard animated, !reduceMotion else { return 0 }
        switch mood {
        case .loading: return abs(sin(t * 7)) * 1.5
        case .sleeping: return sin(t * 0.8) * 1
        default: return 0
        }
    }
}

/// Static drawing in a 100×100 coordinate space, scaled to the available size.
private struct ElephantDrawing: View {
    let mood: ElephantView.Mood
    let wiggle: Double
    let bob: Double

    var body: some View {
        GeometryReader { proxy in
            let s = min(proxy.size.width, proxy.size.height) / 100
            ZStack {
                // Ears
                ear(x: 24, s: s, mirrored: false)
                ear(x: 76, s: s, mirrored: true)

                // Head
                Circle()
                    .fill(ElephantView.skin)
                    .frame(width: 56 * s, height: 54 * s)
                    .position(x: 50 * s, y: 46 * s)

                // Cheeks
                Circle().fill(ElephantView.blush.opacity(0.7))
                    .frame(width: 9 * s).position(x: 33 * s, y: 54 * s)
                Circle().fill(ElephantView.blush.opacity(0.7))
                    .frame(width: 9 * s).position(x: 67 * s, y: 54 * s)

                eyes(s: s)

                // Trunk
                TrunkShape(wiggle: wiggle)
                    .stroke(ElephantView.skin, style: StrokeStyle(lineWidth: 11 * s, lineCap: .round, lineJoin: .round))
                    .frame(width: 100 * s, height: 100 * s)

                if mood == .sleeping {
                    Text("Zzz")
                        .font(.system(size: 12 * s, weight: .heavy, design: .rounded))
                        .foregroundStyle(ElephantView.skinDark)
                        .position(x: 84 * s, y: 14 * s)
                }
                if mood == .confused {
                    Text("?")
                        .font(.system(size: 20 * s, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .position(x: 86 * s, y: 14 * s)
                }
            }
            .rotationEffect(.degrees(mood == .confused ? -8 : 0), anchor: .center)
            .offset(y: -bob * s)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func ear(x: CGFloat, s: CGFloat, mirrored: Bool) -> some View {
        ZStack {
            Ellipse().fill(ElephantView.skinDark)
                .frame(width: 34 * s, height: 40 * s)
            Ellipse().fill(ElephantView.blush.opacity(0.55))
                .frame(width: 22 * s, height: 28 * s)
                .offset(x: (mirrored ? 3 : -3) * s)
        }
        .rotationEffect(.degrees((mirrored ? 1 : -1) * (12 + wiggle * 4)))
        .position(x: x * s, y: 42 * s)
    }

    @ViewBuilder
    private func eyes(s: CGFloat) -> some View {
        if mood == .sleeping {
            ForEach([40.0, 60.0], id: \.self) { x in
                SleepyEye()
                    .stroke(Color.black.opacity(0.8), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round))
                    .frame(width: 8 * s, height: 3 * s)
                    .position(x: x * s, y: 42 * s)
            }
        } else {
            ForEach([40.0, 60.0], id: \.self) { x in
                ZStack {
                    Ellipse().fill(Color.black.opacity(0.85))
                        .frame(width: 6 * s, height: 8 * s)
                    Circle().fill(.white)
                        .frame(width: 2.2 * s)
                        .offset(x: 1 * s, y: -1.8 * s)
                }
                .position(x: x * s, y: 41 * s)
            }
        }
    }
}

/// The trunk: hangs from the face and curls up at the tip. `wiggle` (−1…1) sways it.
private struct TrunkShape: Shape {
    var wiggle: Double

    var animatableData: Double {
        get { wiggle }
        set { wiggle = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        let w = wiggle
        var path = Path()
        path.move(to: p(50, 50))
        path.addCurve(to: p(50 + w * 7, 78),
                      control1: p(51, 62),
                      control2: p(47 + w * 6, 70))
        path.addCurve(to: p(62 + w * 10, 76 - w * 3),
                      control1: p(52 + w * 8, 88),
                      control2: p(62 + w * 10, 86))
        return path
    }
}

private struct SleepyEye: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.midX, y: rect.maxY * 1.6))
        return path
    }
}

/// A friendly empty-state view with Rüssel.
struct MascotMessageView: View {
    var mood: ElephantView.Mood = .idle
    var title: LocalizedStringKey
    var message: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 12) {
            ElephantView(mood: mood)
                .frame(width: 120, height: 120)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .frame(maxWidth: 360)
    }
}

/// The app icon artwork: Rüssel on a soft gradient. Rendered to PNG for the asset catalog.
struct AppIconArtwork: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.99, green: 0.83, blue: 0.55),
                                    Color(red: 0.98, green: 0.60, blue: 0.45)],
                           startPoint: .top, endPoint: .bottom)
            ElephantView(mood: .idle, animated: false)
                .frame(width: 820, height: 820)
                .offset(y: 30)
        }
        .frame(width: 1024, height: 1024)
    }
}

#Preview("App-Icon") {
    AppIconArtwork()
        .scaleEffect(0.3)
        .frame(width: 320, height: 320)
}

#Preview("Stimmungen") {
    HStack(spacing: 20) {
        ElephantView(mood: .idle)
        ElephantView(mood: .loading)
        ElephantView(mood: .sleeping)
        ElephantView(mood: .confused)
    }
    .frame(height: 120)
    .padding()
}
