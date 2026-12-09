import SwiftUI

/// Фон: глубокий космос с мерцающими звёздами и туманностями.
struct StarfieldView: View {
    private struct Star {
        let x: Double, y: Double, size: Double, phase: Double, speed: Double, hue: Double
    }

    private let stars: [Star] = {
        var generator = SeededGenerator(seed: 42)
        return (0..<220).map { _ in
            Star(x: .random(in: 0...1, using: &generator),
                 y: .random(in: 0...1, using: &generator),
                 size: .random(in: 0.4...1.8, using: &generator),
                 phase: .random(in: 0...(2 * .pi), using: &generator),
                 speed: .random(in: 0.3...1.4, using: &generator),
                 hue: .random(in: 0...1, using: &generator))
        }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                // Туманности
                let nebulae: [(CGPoint, CGFloat, Color)] = [
                    (CGPoint(x: size.width * 0.15, y: size.height * 0.18), size.width * 0.9, Theme.violet.opacity(0.22)),
                    (CGPoint(x: size.width * 0.95, y: size.height * 0.55), size.width * 0.8, Theme.magenta.opacity(0.12)),
                    (CGPoint(x: size.width * 0.3, y: size.height * 1.0), size.width * 0.9, Theme.cyan.opacity(0.10)),
                ]
                for (center, radius, color) in nebulae {
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect),
                                 with: .radialGradient(Gradient(colors: [color, .clear]),
                                                       center: center, startRadius: 0, endRadius: radius))
                }
                // Звёзды
                for star in stars {
                    let twinkle = 0.45 + 0.55 * (0.5 + 0.5 * sin(t * star.speed + star.phase))
                    let point = CGPoint(x: star.x * size.width, y: star.y * size.height)
                    let rect = CGRect(x: point.x - star.size / 2, y: point.y - star.size / 2, width: star.size, height: star.size)
                    let color = star.hue > 0.85 ? Theme.cyan : (star.hue > 0.7 ? Theme.magenta : .white)
                    context.fill(Path(ellipseIn: rect), with: .color(color.opacity(twinkle)))
                }
            }
        }
        .background(
            LinearGradient(colors: [Theme.deep, Theme.space, .black], startPoint: .top, endPoint: .bottom)
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Детерминированный генератор, чтобы звёзды не «прыгали» между перерисовками.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
