import SwiftUI

/// Анимированная «сингулярность»: горизонт событий, линзированное фотонное кольцо
/// и аккреционный диск из частиц, по спирали падающих внутрь.
/// Чем активнее загрузки, тем быстрее вращается диск.
struct SingularityView: View {
    /// 0 — покой, 1 — максимальная активность.
    var intensity: Double
    /// Общий прогресс текущих загрузок (nil — ничего не качается).
    var progress: Double?
    /// Увеличивается при каждой новой ссылке — запускает ударную волну.
    var pulse: Int
    /// Подсветка при перетаскивании ссылки (macOS).
    var isTargeted: Bool = false

    @State private var shockwave: CGFloat = 0
    @State private var shockOpacity: Double = 0
    @State private var clock = DiskClock()

    /// Плавно накапливает фазы вращения/падения, чтобы смена скорости не давала рывков.
    private final class DiskClock {
        private var last: Double?
        private(set) var energy = 0.3
        private(set) var spinPhase = 0.0
        private(set) var flowPhase = 0.0

        func step(now: Double, target: Double) {
            let dt = min(max(now - (last ?? now), 0), 0.1)
            last = now
            energy += (target - energy) * min(dt * 1.6, 1)
            spinPhase += dt * (0.35 + energy * 1.4)
            flowPhase += dt * (0.035 + energy * 0.09)
        }
    }

    private struct Particle {
        let seed: Double, angle: Double, speed: Double, size: Double, warmth: Double, lane: Double
    }

    private static let particles: [Particle] = {
        var generator = SeededGenerator(seed: 7)
        return (0..<420).map { _ in
            Particle(seed: .random(in: 0...1, using: &generator),
                     angle: .random(in: 0...(2 * .pi), using: &generator),
                     speed: .random(in: 0.6...1.3, using: &generator),
                     size: .random(in: 0.8...2.6, using: &generator),
                     warmth: .random(in: 0...1, using: &generator),
                     lane: .random(in: -1...1, using: &generator))
        }
    }()

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                TimelineView(.animation) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    Canvas { context, size in
                        draw(in: &context, size: size, time: t)
                    }
                }

                // Ударная волна при «поглощении» ссылки
                Circle()
                    .strokeBorder(Theme.neon, lineWidth: 2)
                    .frame(width: side * (0.3 + shockwave * 0.9), height: side * (0.3 + shockwave * 0.9))
                    .opacity(shockOpacity)
                    .blur(radius: 1 + shockwave * 4)
                    .blendMode(.screen)

                // Кольцо прогресса
                if let progress {
                    Circle()
                        .trim(from: 0, to: max(0.002, progress))
                        .stroke(Theme.disk, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: side * 0.98, height: side * 0.98)
                        .shadow(color: Theme.cyan.opacity(0.8), radius: 8)
                        .animation(.easeOut(duration: 0.3), value: progress)
                }

                centerLabel(side: side)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: pulse) { _, _ in fireShockwave() }
    }

    @ViewBuilder
    private func centerLabel(side: CGFloat) -> some View {
        Group {
            if let progress {
                Text("\(Int((progress * 100).rounded()))%")
                    .font(Theme.mono(side * 0.075, weight: .bold))
                    .foregroundStyle(Theme.neon)
                    .contentTransition(.numericText())
            } else {
                Image(systemName: isTargeted ? "arrow.down.circle.fill" : "doc.on.clipboard")
                    .font(.system(size: side * 0.07, weight: .light))
                    .foregroundStyle(.white.opacity(isTargeted ? 0.95 : 0.35))
                    .symbolEffect(.pulse, options: .repeating, isActive: isTargeted)
            }
        }
        .allowsHitTesting(false)
    }

    private func fireShockwave() {
        shockwave = 0
        shockOpacity = 1
        withAnimation(.easeOut(duration: 1.1)) {
            shockwave = 1
            shockOpacity = 0
        }
    }

    // MARK: - Отрисовка

    private func draw(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2
        let horizon = radius * 0.27
        let inner = radius * 0.34
        let outer = radius * 0.96
        let tilt = 0.26
        clock.step(now: t, target: min(max(intensity + (isTargeted ? 0.4 : 0), 0), 1.4))
        let energy = clock.energy
        let spinPhase = clock.spinPhase
        let flowPhase = clock.flowPhase

        // 1. Внешнее свечение
        let haloRadius = radius * 1.0
        context.fill(Path(ellipseIn: CGRect(x: center.x - haloRadius, y: center.y - haloRadius,
                                            width: haloRadius * 2, height: haloRadius * 2)),
                     with: .radialGradient(Gradient(colors: [Theme.violet.opacity(0.35 + 0.2 * energy),
                                                             Theme.magenta.opacity(0.10), .clear]),
                                           center: center, startRadius: horizon, endRadius: haloRadius))

        // 2. Задняя половина диска (над горизонтом)
        drawDiskBand(in: &context, center: center, inner: inner, outer: outer, tilt: tilt, back: true, energy: energy, t: t)
        drawParticles(in: &context, center: center, inner: inner, outer: outer, tilt: tilt, back: true, spinPhase: spinPhase, flowPhase: flowPhase, energy: energy)

        // 3. Фотонное кольцо — свет диска, изогнутый гравитацией вокруг горизонта
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: radius * 0.04))
            let ring = Path(ellipseIn: CGRect(x: center.x - horizon * 1.22, y: center.y - horizon * 1.22,
                                              width: horizon * 2.44, height: horizon * 2.44))
            layer.stroke(ring, with: .conicGradient(Gradient(colors: [Theme.amber, Theme.magenta, Theme.violet, Theme.cyan, Theme.amber]),
                                                    center: center, angle: .radians(spinPhase * 0.6)),
                         lineWidth: horizon * 0.22)
        }
        let photon = Path(ellipseIn: CGRect(x: center.x - horizon * 1.08, y: center.y - horizon * 1.08,
                                            width: horizon * 2.16, height: horizon * 2.16))
        context.stroke(photon, with: .color(.white.opacity(0.75 + 0.25 * sin(t * 2))), lineWidth: 1.2)

        // 4. Горизонт событий
        let hole = Path(ellipseIn: CGRect(x: center.x - horizon, y: center.y - horizon,
                                          width: horizon * 2, height: horizon * 2))
        context.fill(hole, with: .radialGradient(Gradient(colors: [.black, .black, Color(white: 0.02)]),
                                                 center: center, startRadius: 0, endRadius: horizon))

        // 5. Передняя половина диска (перекрывает горизонт)
        drawDiskBand(in: &context, center: center, inner: inner, outer: outer, tilt: tilt, back: false, energy: energy, t: t)
        drawParticles(in: &context, center: center, inner: inner, outer: outer, tilt: tilt, back: false, spinPhase: spinPhase, flowPhase: flowPhase, energy: energy)
    }

    private func drawDiskBand(in context: inout GraphicsContext, center: CGPoint, inner: CGFloat, outer: CGFloat,
                              tilt: CGFloat, back: Bool, energy: Double, t: Double) {
        context.drawLayer { layer in
            // Отсекаем нужную половину
            let half = back
                ? CGRect(x: center.x - outer * 1.2, y: center.y - outer, width: outer * 2.4, height: outer)
                : CGRect(x: center.x - outer * 1.2, y: center.y, width: outer * 2.4, height: outer)
            layer.clip(to: Path(half))
            layer.addFilter(.blur(radius: outer * 0.035))
            layer.translateBy(x: center.x, y: center.y)
            layer.scaleBy(x: 1, y: tilt)

            var annulus = Path()
            annulus.addEllipse(in: CGRect(x: -outer, y: -outer, width: outer * 2, height: outer * 2))
            annulus.addEllipse(in: CGRect(x: -inner, y: -inner, width: inner * 2, height: inner * 2))
            let alpha = 0.45 + 0.35 * energy
            layer.fill(annulus,
                       with: .conicGradient(Gradient(colors: [
                           Theme.amber.opacity(alpha), Theme.magenta.opacity(alpha * 0.8),
                           Theme.violet.opacity(alpha * 0.5), Theme.cyan.opacity(alpha * 0.7),
                           Theme.amber.opacity(alpha),
                       ]), center: .zero, angle: .radians(t * 0.4)),
                       style: FillStyle(eoFill: true))
            // Горячая внутренняя кромка
            layer.fill(annulus,
                       with: .radialGradient(Gradient(colors: [.white.opacity(0.55 * alpha), .clear]),
                                             center: .zero, startRadius: inner, endRadius: inner + (outer - inner) * 0.35),
                       style: FillStyle(eoFill: true))
        }
    }

    private func drawParticles(in context: inout GraphicsContext, center: CGPoint, inner: CGFloat, outer: CGFloat,
                               tilt: CGFloat, back: Bool, spinPhase: Double, flowPhase: Double, energy: Double) {
        let cx = Double(center.x), cy = Double(center.y)
        let rIn = Double(inner), rOut = Double(outer), k = Double(tilt)
        let brightness = 0.35 + 0.65 * min(max(energy, 0.3), 1)
        context.blendMode = .plusLighter
        for p in Self.particles {
            // Жизненный цикл: частица рождается на краю и по спирали уходит внутрь.
            let life: Double = (p.seed + flowPhase * p.speed).truncatingRemainder(dividingBy: 1)
            let r: Double = rOut - (rOut - rIn) * pow(life, 0.85) + p.lane * 4
            // Чем ближе к центру, тем быстрее вращение (почти по Кеплеру).
            let theta: Double = p.angle + spinPhase * p.speed * (rOut / max(r, 1)) * 0.55
            let sinT = sin(theta)
            if back != (sinT < 0) { continue }

            let x: Double = cx + r * cos(theta)
            let y: Double = cy + r * sinT * k
            let fade: Double = min(life * 6, 1) * min((1 - life) * 4, 1)
            let doppler: Double = 0.55 + 0.45 * cos(theta)   // одна сторона диска «приближается» и ярче
            let alpha: Double = fade * doppler * brightness
            let heat: Double = 1 - (r - rIn) / (rOut - rIn)
            let color: Color = heat > 0.75 ? .white : (p.warmth > 0.55 ? Theme.amber : (p.warmth > 0.25 ? Theme.magenta : Theme.cyan))
            let s: Double = p.size * (0.7 + heat * 0.8)
            let rect = CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s)
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
        }
        context.blendMode = .normal
    }
}

#Preview {
    SingularityView(intensity: 0.8, progress: 0.42, pulse: 0)
        .padding(40)
        .background(Theme.space)
}
