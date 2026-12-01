import AppKit
import SwiftUI
import IslandCore

/// The now-playing pill. At rest it's just the cover and a few bars that dance while the music
/// plays; hover and it opens into the track, a scrubber, and the controls.
struct SpotifyPill: View {
    @ObservedObject var player: SpotifyPlayer
    let header: CGFloat
    @Namespace private var space

    var body: some View {
        let size = player.size(header: header)
        let expanded = player.isExpanded
        let shape = RoundedRectangle(cornerRadius: expanded ? 20 : header / 2, style: .continuous)

        ZStack(alignment: .topLeading) {
            shape.fill(Color.black)
            shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
            Group {
                if expanded {
                    full.transition(.opacity)
                } else {
                    compact.transition(.opacity)
                }
            }
            .clipShape(shape)
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(expanded ? 0.3 : 0.15), radius: expanded ? 14 : 6, y: 4)
        .opacity(player.isVisible ? 1 : 0)
    }

    private var art: CGFloat { header - 8 }

    private var compact: some View {
        HStack(spacing: 0) {
            Artwork(image: player.artwork, corner: 5)
                .matchedGeometryEffect(id: "art", in: space)
                .frame(width: art, height: art)
            Spacer(minLength: 0)
            Bars(playing: player.playing)
                .matchedGeometryEffect(id: "bars", in: space)
            Spacer(minLength: 0)
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(width: SpotifyPlayer.compactWidth, height: header)
        .contentShape(Rectangle())
        .onTapGesture { player.open() }
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Artwork(image: player.artwork, corner: 8)
                    .matchedGeometryEffect(id: "art", in: space)
                    .frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(player.track?.title ?? "")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(player.track?.artist ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
                .padding(.top, 8)
                Spacer(minLength: 4)
                Bars(playing: player.playing)
                    .matchedGeometryEffect(id: "bars", in: space)
                    .padding(.top, 10)
            }
            .contentShape(Rectangle())
            .onTapGesture { player.open() }

            Scrubber(player: player)
                .padding(.top, 12)

            HStack(spacing: 30) {
                Control(symbol: "backward.fill", size: 14) { player.previous() }
                Control(symbol: player.playing ? "pause.fill" : "play.fill", size: 20) { player.playPause() }
                Control(symbol: "forward.fill", size: 14) { player.next() }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .frame(width: SpotifyPlayer.expandedWidth, height: SpotifyPlayer.expandedHeight, alignment: .top)
    }
}

/// Cover art, with a quiet note standing in until it loads.
private struct Artwork: View {
    let image: NSImage?
    let corner: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            shape.fill(Color.white.opacity(0.1))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                GeometryReader { geo in
                    Image(systemName: "music.note")
                        .font(.system(size: geo.size.width * 0.45, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.35))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipShape(shape)
    }
}

/// Elapsed and remaining time around a thin bar. Drag or click it to seek.
private struct Scrubber: View {
    @ObservedObject var player: SpotifyPlayer
    @State private var scrubbing: Double?
    @State private var hover = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = max(player.track?.duration ?? 0, 1)
            let position = scrubbing ?? player.position(at: context.date)
            let active = hover || scrubbing != nil

            VStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule()
                            .fill(active ? SpotifyPlayer.green : Color.white.opacity(0.85))
                            .frame(width: max(0, geo.size.width * position / duration))
                    }
                    .frame(height: active ? 5 : 3)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { scrubbing = Self.clamp($0.location.x / geo.size.width) * duration }
                        .onEnded { value in
                            player.seek(to: Self.clamp(value.location.x / geo.size.width) * duration)
                            scrubbing = nil
                        })
                }
                .frame(height: 10)
                .onHover { hover = $0 }
                .animation(.easeOut(duration: 0.15), value: active)

                HStack {
                    Text(Session.clock(position))
                    Spacer()
                    Text("-" + Session.clock(duration - position))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
}

private struct Control: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 38, height: 32)
                .background(Circle().fill(Color.white.opacity(hover ? 0.1 : 0)).frame(width: 32, height: 32))
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }

    private struct Press: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(.white.opacity(configuration.isPressed ? 0.6 : 0.92))
                .scaleEffect(configuration.isPressed ? 0.86 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }
}

/// Four little bars in Spotify green that bounce while music plays and settle into dots when it stops.
/// They're animated by Core Animation, so the dancing costs the app nothing.
private struct Bars: NSViewRepresentable {
    var playing: Bool

    static let size = CGSize(width: 13, height: 12)

    func makeNSView(context: Context) -> BarsView { BarsView() }

    func updateNSView(_ view: BarsView, context: Context) { view.set(playing: playing) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BarsView, context: Context) -> CGSize? { Self.size }

    final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var playing: Bool?

        // Each bar has its own rhythm, so together they never look like a loop.
        private static let rhythms: [(values: [CGFloat], duration: CFTimeInterval)] = [
            ([0.35, 0.9, 0.5, 1.0, 0.3, 0.75, 0.35], 1.1),
            ([0.8, 0.4, 1.0, 0.55, 0.9, 0.3, 0.8], 0.9),
            ([0.5, 1.0, 0.35, 0.7, 0.45, 0.95, 0.5], 1.25),
            ([0.9, 0.5, 0.75, 0.3, 1.0, 0.6, 0.9], 1.0),
        ]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for bar in bars {
                bar.cornerRadius = 1
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            let width: CGFloat = 2, gap = (bounds.width - width * 4) / 3
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for (i, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
                bar.position = CGPoint(x: CGFloat(i) * (width + gap) + width / 2, y: bounds.midY)
            }
        }

        func set(playing: Bool) {
            guard playing != self.playing else { return }
            self.playing = playing
            let green = NSColor(SpotifyPlayer.green).cgColor
            let rest = NSColor.white.withAlphaComponent(0.35).cgColor
            for (i, bar) in bars.enumerated() {
                bar.backgroundColor = playing ? green : rest
                if playing {
                    let rhythm = Self.rhythms[i]
                    let dance = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    dance.values = rhythm.values
                    dance.duration = rhythm.duration
                    dance.calculationMode = .cubic
                    dance.repeatCount = .infinity
                    dance.timeOffset = Double(i) * 0.17
                    bar.removeAnimation(forKey: "settle")
                    Self.quietly { bar.transform = CATransform3DIdentity }
                    bar.add(dance, forKey: "dance")
                } else {
                    let current = bar.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat ?? 1
                    bar.removeAnimation(forKey: "dance")
                    let settle = CABasicAnimation(keyPath: "transform.scale.y")
                    settle.fromValue = current
                    settle.toValue = 0.18
                    settle.duration = 0.3
                    settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    Self.quietly { bar.transform = CATransform3DMakeScale(1, 0.18, 1) }
                    bar.add(settle, forKey: "settle")
                }
            }
        }

        private static func quietly(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }
    }
}
