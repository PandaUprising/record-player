import SwiftUI
import UIKit
import Observation

@Observable
@MainActor
final class VinylRotationController {
    static let revolutionDuration: TimeInterval = 5.45
    static let revolutionsPerMinute = 60 / revolutionDuration
    static let accelerationDuration: TimeInterval = 0.8
    static let decelerationDuration: TimeInterval = 1.2

    private struct Segment {
        let startDate: Date
        let startAngle: Double
        let startVelocity: Double
        let targetVelocity: Double
        let duration: TimeInterval
    }

    private var segment = Segment(startDate: .now, startAngle: 0, startVelocity: 0, targetVelocity: 0, duration: 0)
    private var settleTask: Task<Void, Never>?
    private(set) var targetIsPlaying = false
    private(set) var isAnimating = false

    var targetVelocity: Double { 360 / Self.revolutionDuration }

    func setPlaying(_ playing: Bool, at date: Date = .now) {
        guard playing != targetIsPlaying else { return }
        let state = state(at: date)
        targetIsPlaying = playing
        settleTask?.cancel()
        segment = Segment(
            startDate: date,
            startAngle: state.angle,
            startVelocity: state.velocity,
            targetVelocity: playing ? targetVelocity : 0,
            duration: playing ? Self.accelerationDuration : Self.decelerationDuration
        )
        isAnimating = true

        guard !playing else { return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.decelerationDuration))
            guard !Task.isCancelled else { return }
            self?.isAnimating = false
        }
    }

    func angle(at date: Date) -> Double {
        normalized(state(at: date).angle)
    }

    func velocity(at date: Date) -> Double {
        state(at: date).velocity
    }

    private func state(at date: Date) -> (angle: Double, velocity: Double) {
        let elapsed = max(date.timeIntervalSince(segment.startDate), 0)
        guard segment.duration > 0 else {
            return (segment.startAngle + segment.targetVelocity * elapsed, segment.targetVelocity)
        }

        let transitionTime = min(elapsed, segment.duration)
        let acceleration = (segment.targetVelocity - segment.startVelocity) / segment.duration
        let transitionAngle = segment.startAngle
            + segment.startVelocity * transitionTime
            + 0.5 * acceleration * transitionTime * transitionTime
        guard elapsed > segment.duration else {
            return (transitionAngle, segment.startVelocity + acceleration * transitionTime)
        }
        return (transitionAngle + segment.targetVelocity * (elapsed - segment.duration), segment.targetVelocity)
    }

    private func normalized(_ angle: Double) -> Double {
        let remainder = angle.truncatingRemainder(dividingBy: 360)
        return remainder >= 0 ? remainder : remainder + 360
    }
}

enum TonearmDestination: Equatable {
    case record
    case rest
}

struct TonearmGeometry: Equatable {
    let size: CGFloat
    let pivot: CGPoint
    let recordCenter: CGPoint
    let playableRadius: CGFloat
    let armLength: CGFloat
    let restAngle: Double
    let minimumRecordAngle: Double
    let maximumRecordAngle: Double

    static func portrait(size: CGFloat) -> Self {
        Self(
            size: size,
            pivot: CGPoint(x: size * 0.89, y: size * 0.06),
            recordCenter: CGPoint(x: size * 0.425, y: size * 0.525),
            playableRadius: size * 0.365,
            armLength: size * 0.60,
            restAngle: 3,
            minimumRecordAngle: 14,
            maximumRecordAngle: 25
        )
    }

    static func landscape(size: CGFloat) -> Self {
        Self(
            size: size,
            pivot: CGPoint(x: size * 0.975, y: size * 0.055),
            recordCenter: CGPoint(x: size * 0.50, y: size * 0.50),
            playableRadius: size * 0.50,
            armLength: size * 0.76,
            restAngle: 2,
            minimumRecordAngle: 14,
            maximumRecordAngle: 27
        )
    }

    func destination(for location: CGPoint) -> TonearmDestination {
        hypot(location.x - recordCenter.x, location.y - recordCenter.y) <= playableRadius ? .record : .rest
    }

    func clampedAngle(for location: CGPoint) -> Double {
        let deltaX = location.x - pivot.x
        let deltaY = location.y - pivot.y
        let angle = atan2(-deltaX, deltaY) * 180 / .pi
        return min(max(angle, minimumRecordAngle), maximumRecordAngle)
    }

    func recordAngle(for groovePosition: Double) -> Double {
        minimumRecordAngle + (maximumRecordAngle - minimumRecordAngle) * min(max(groovePosition, 0), 1)
    }

    func groovePosition(for angle: Double) -> Double {
        min(max((angle - minimumRecordAngle) / (maximumRecordAngle - minimumRecordAngle), 0), 1)
    }
}

struct TurntableView: View {
    let track: PlayerTrack
    let fallbackArtworkURL: URL?
    let vinylStyle: VinylStyle
    let vinylColourChoice: VinylColourChoice
    let isPlaying: Bool
    let isArmOnRecord: Bool
    let rotationController: VinylRotationController
    let isVisible: Bool
    let tonearmGroovePosition: Double
    let onTonearmLanding: (TonearmDestination, Double?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size.width

            ZStack {
                plinth
                platter(size: size)
                InteractiveTonearm(
                    geometry: .portrait(size: size),
                    accent: vinylColourChoice.resolvedColor(for: track),
                    isOnRecord: isArmOnRecord,
                    groovePosition: tonearmGroovePosition,
                    onLanding: onTonearmLanding
                )
                cornerDetails
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Turntable, \(track.title) by \(track.artist), tonearm \(isArmOnRecord ? "on record" : "at rest")")
        .accessibilityHint("Double tap to \(isArmOnRecord ? "pause" : "play")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTonearmLanding(isArmOnRecord ? .rest : .record, nil) }
    }

    private var plinth: some View {
        RoundedRectangle(cornerRadius: 32, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(red: 0.20, green: 0.17, blue: 0.19), Color(red: 0.105, green: 0.09, blue: 0.11)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay { RoundedRectangle(cornerRadius: 32).stroke(.white.opacity(0.09), lineWidth: 1) }
            .shadow(color: .black.opacity(0.5), radius: 28, y: 18)
    }

    private func platter(size: CGFloat) -> some View {
        let recordSize = size * 0.73
        return ZStack {
            Circle()
                .fill(.black.opacity(0.48))
                .frame(width: recordSize + 18, height: recordSize + 18)
                .shadow(color: .black.opacity(0.65), radius: 14, y: 9)

            VinylRecordView(
                track: track,
                fallbackArtworkURL: fallbackArtworkURL,
                style: vinylStyle,
                colourChoice: vinylColourChoice,
                labelStyle: .artwork,
                rotationController: rotationController,
                isVisible: isVisible,
                reduceMotion: reduceMotion
            )
            .frame(width: recordSize, height: recordSize)
        }
        .offset(x: -size * 0.075, y: size * 0.025)
    }

    private var cornerDetails: some View {
        VStack {
            HStack { deckScrew; Spacer(); deckScrew }
            Spacer()
            HStack {
                HStack(spacing: 7) {
                    Circle()
                        .fill(isPlaying ? vinylColourChoice.resolvedColor(for: track) : .gray)
                        .frame(width: 7, height: 7)
                    Text(isPlaying ? "33 RPM" : "READY")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                deckScrew
            }
        }
        .padding(18)
    }

    private var deckScrew: some View {
        Circle()
            .fill(Color(white: 0.22))
            .frame(width: 9, height: 9)
            .overlay { Rectangle().fill(.black.opacity(0.55)).frame(width: 5, height: 1) }
    }
}

enum VinylLabelStyle: Equatable { case artwork, typography }

struct VinylRecordView: View {
    let track: PlayerTrack
    let fallbackArtworkURL: URL?
    let style: VinylStyle
    let colourChoice: VinylColourChoice
    let labelStyle: VinylLabelStyle
    let rotationController: VinylRotationController
    let isVisible: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: animationIsPaused)) { context in
            let degrees = reduceMotion ? 0 : rotationController.angle(at: context.date)

            VinylRecordSurface(
                track: track,
                fallbackArtworkURL: fallbackArtworkURL,
                style: style,
                colourChoice: colourChoice,
                labelStyle: labelStyle
            )
            .equatable()
            .rotationEffect(.degrees(degrees))
        }
    }

    private var animationIsPaused: Bool {
        VinylAnimationPolicy.isPaused(
            reduceMotion: reduceMotion,
            isVisible: isVisible,
            isAnimating: rotationController.isAnimating
        )
    }
}

enum VinylAnimationPolicy {
    static func isPaused(reduceMotion: Bool, isVisible: Bool, isAnimating: Bool) -> Bool {
        reduceMotion || !isVisible || !isAnimating
    }
}

struct VinylRenderKey: Equatable {
    let trackID: String
    let title: String
    let artist: String
    let album: String
    let artworkIdentifier: String?
    let artworkURL: URL?
    let fallbackArtworkURL: URL?
    let artworkDataCount: Int?
    let artworkColours: [ArtworkColour]
    let palette: ArtworkPalette
    let style: VinylStyle
    let colourChoice: VinylColourChoice
    let labelStyle: VinylLabelStyle

    init(
        track: PlayerTrack,
        fallbackArtworkURL: URL?,
        style: VinylStyle,
        colourChoice: VinylColourChoice,
        labelStyle: VinylLabelStyle
    ) {
        trackID = track.id
        title = track.title
        artist = track.artist
        album = track.album
        artworkIdentifier = track.artworkIdentifier
        artworkURL = track.artworkURL
        self.fallbackArtworkURL = fallbackArtworkURL
        artworkDataCount = track.artworkData?.count
        artworkColours = track.artworkColours
        palette = track.palette
        self.style = style
        self.colourChoice = colourChoice
        self.labelStyle = labelStyle
    }
}

private struct VinylRecordSurface: View, Equatable {
    let track: PlayerTrack
    let fallbackArtworkURL: URL?
    let style: VinylStyle
    let colourChoice: VinylColourChoice
    let labelStyle: VinylLabelStyle

    private var renderKey: VinylRenderKey {
        VinylRenderKey(
            track: track,
            fallbackArtworkURL: fallbackArtworkURL,
            style: style,
            colourChoice: colourChoice,
            labelStyle: labelStyle
        )
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.renderKey == rhs.renderKey
    }

    var body: some View {
        ZStack {
            VinylSurface(
                style: style,
                colours: style == .splatter
                    ? colourChoice.resolvedSplatterPalette(for: track)
                    : colourChoice.resolvedPalette(for: track),
                seed: StableVinylSeed.value(for: track.artworkIdentifier ?? track.id)
            )

            ForEach(1..<13) { groove in
                Circle()
                    .stroke(.white.opacity(groove.isMultiple(of: 3) ? 0.10 : 0.04), lineWidth: 0.7)
                    .padding(CGFloat(groove) * 5.7)
            }

            recordLabel
                .frame(width: 108, height: 108)

            Circle().fill(.black).frame(width: 9, height: 9)
                .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1))
        }
        .clipShape(Circle())
        .overlay(Circle().stroke(.white.opacity(style == .translucent ? 0.28 : 0.12), lineWidth: 1))
        .drawingGroup(opaque: false, colorMode: .linear)
    }

    @ViewBuilder private var recordLabel: some View {
        switch labelStyle {
        case .artwork:
            TrackArtworkView(track: track, fallbackURL: fallbackArtworkURL)
                .clipShape(Circle())
                .overlay(Circle().stroke(.white.opacity(0.24), lineWidth: 1))
        case .typography:
            TypographyRecordLabel(track: track, colour: colourChoice.resolvedColor(for: track))
        }
    }
}

struct TrackArtworkView: View {
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    let track: PlayerTrack
    let fallbackURL: URL?
    @State private var image: UIImage?
    @State private var displayedImageKey = ""
    @State private var activeRequestKey = ""

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: track.palette.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                fallback.opacity(image == nil ? 1 : 0)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .id(displayedImageKey)
                        .transition(.opacity)
                } else if hasArtworkSource {
                    ProgressView().tint(.white)
                }
            }
            .clipped()
            .task(id: requestKey(for: proxy.size)) {
                await loadArtwork(targetSize: proxy.size)
            }
        }
    }

    private var sourceKey: String {
        if track.artworkData != nil {
            return "data:\(track.artworkIdentifier ?? track.id):\(track.artworkData?.count ?? 0)"
        }
        return "url:\((track.artworkURL ?? fallbackURL)?.absoluteString ?? "fallback")"
    }

    private var hasArtworkSource: Bool {
        track.artworkData != nil || track.artworkURL != nil || fallbackURL != nil
    }

    private func requestKey(for targetSize: CGSize) -> String {
        let pixels = Int((max(targetSize.width, targetSize.height) * displayScale).rounded())
        return "\(sourceKey)#\(pixels)"
    }

    private func loadArtwork(targetSize: CGSize) async {
        let requestKey = requestKey(for: targetSize)
        activeRequestKey = requestKey

        let loadedImage: UIImage?
        if let data = track.artworkData {
            loadedImage = await artworkStore.image(
                for: data,
                identifier: track.artworkIdentifier ?? track.id,
                targetSize: targetSize,
                scale: displayScale
            )
        } else if let url = track.artworkURL ?? fallbackURL {
            loadedImage = await artworkStore.image(for: url, targetSize: targetSize, scale: displayScale)
        } else {
            loadedImage = nil
        }

        guard !Task.isCancelled, activeRequestKey == requestKey else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            image = loadedImage
            displayedImageKey = requestKey
        }
    }

    private var fallback: some View {
        VStack(spacing: 5) {
            Image(systemName: "music.note")
            Text(track.album).font(.caption2.weight(.bold)).lineLimit(2)
        }
        .padding()
        .foregroundStyle(.white.opacity(0.9))
    }
}

struct InteractiveTonearm: View {
    let geometry: TonearmGeometry
    let accent: Color
    let isOnRecord: Bool
    let groovePosition: Double
    let onLanding: (TonearmDestination, Double?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragAngle: Double?
    @State private var dragDestination: TonearmDestination?
    @State private var landingCount = 0

    var body: some View {
        arm
            .frame(width: geometry.size * 0.18, height: geometry.armLength, alignment: .top)
            .rotationEffect(.degrees(displayAngle), anchor: .top)
            .position(x: geometry.pivot.x, y: geometry.pivot.y + geometry.armLength / 2)
            .contentShape(Rectangle())
            .gesture(dragGesture)
            .scaleEffect(dragAngle == nil || reduceMotion ? 1 : 1.035, anchor: .top)
            .shadow(color: .black.opacity(dragAngle == nil ? 0.2 : 0.55), radius: dragAngle == nil ? 4 : 12, y: dragAngle == nil ? 3 : 9)
            .animation(.spring(response: 0.55, dampingFraction: 0.76), value: displayAngle)
            .animation(.easeOut(duration: 0.16), value: dragAngle != nil)
            .sensoryFeedback(.selection, trigger: dragDestination)
            .sensoryFeedback(.impact(weight: .light), trigger: landingCount)
            .accessibilityLabel("Tonearm")
            .accessibilityValue(isOnRecord ? "On record" : "At rest")
            .accessibilityHint("Double tap to \(isOnRecord ? "pause" : "play")")
            .accessibilityAction { land(isOnRecord ? .rest : .record, angle: nil) }
            .frame(width: geometry.size, height: geometry.size)
            .coordinateSpace(.named("tonearm-\(geometry.size)"))
    }

    private var arm: some View {
        ZStack(alignment: .top) {
            Circle()
                .fill(RadialGradient(colors: [.gray, Color(white: 0.16)], center: .topLeading, startRadius: 1, endRadius: 28))
                .frame(width: geometry.size * 0.13, height: geometry.size * 0.13)
                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))

            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.86), .gray, .white.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                .frame(width: geometry.size * 0.026, height: geometry.armLength * 0.78)
                .offset(y: geometry.size * 0.075)

            RoundedRectangle(cornerRadius: 4)
                .fill(Color(white: 0.10))
                .frame(width: geometry.size * 0.075, height: geometry.size * 0.13)
                .overlay(alignment: .bottom) {
                    Capsule().fill(accent).frame(width: geometry.size * 0.045, height: 4).padding(.bottom, 7)
                }
                .offset(y: geometry.armLength * 0.82)
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("tonearm-\(geometry.size)"))
            .onChanged { value in
                let distance = hypot(value.translation.width, value.translation.height)
                guard distance >= 5 else { return }
                dragAngle = geometry.clampedAngle(for: value.location)
                dragDestination = geometry.destination(for: value.location)
            }
            .onEnded { value in
                let distance = hypot(value.translation.width, value.translation.height)
                guard distance >= 5 else {
                    land(isOnRecord ? .rest : .record, angle: nil)
                    return
                }
                let destination = geometry.destination(for: value.location)
                land(destination, angle: geometry.clampedAngle(for: value.location))
            }
    }

    private var displayAngle: Double {
        if let dragAngle { return dragAngle }
        return isOnRecord ? geometry.recordAngle(for: groovePosition) : geometry.restAngle
    }

    private func land(_ destination: TonearmDestination, angle: Double?) {
        let position = angle.map(geometry.groovePosition(for:))
        dragAngle = nil
        dragDestination = nil
        landingCount += 1
        onLanding(destination, position)
    }
}

private struct VinylSurface: View {
    let style: VinylStyle
    let colours: [Color]
    let seed: UInt64

    private var baseColour: Color { colours.first ?? .gray }
    private var patternColours: [Color] { colours.count > 1 ? Array(colours.dropFirst()) : [.white, .black] }

    var body: some View {
        ZStack {
            base
            if style == .marbled { marbling }
            if style == .splatter { splatter }
            RadialGradient(colors: [.white.opacity(0.16), .clear, .black.opacity(0.26)], center: .topLeading, startRadius: 4, endRadius: 220)
        }
        .clipShape(Circle())
    }

    @ViewBuilder private var base: some View {
        switch style {
        case .classic:
            RadialGradient(colors: [Color(white: 0.16), .black], center: .center, startRadius: 8, endRadius: 210)
        case .translucent:
            RadialGradient(
                colors: [baseColour.opacity(0.88), (colours.dropFirst().first ?? baseColour).opacity(0.62), baseColour.opacity(0.94)],
                center: .center,
                startRadius: 10,
                endRadius: 220
            )
        case .marbled:
            baseColour.opacity(0.92)
        case .splatter:
            RadialGradient(colors: [baseColour.opacity(0.9), baseColour.opacity(0.72)], center: .center, startRadius: 8, endRadius: 220)
        }
    }

    private var marbling: some View {
        Canvas { context, size in
            for index in 0..<11 {
                var path = Path()
                let y = size.height * CGFloat(index + 1) / 12
                path.move(to: CGPoint(x: -20, y: y))
                for step in 0...8 {
                    let x = size.width * CGFloat(step) / 8
                    let wave = sin(CGFloat(step + index) * 1.45) * (9 + CGFloat(index % 3) * 4)
                    path.addLine(to: CGPoint(x: x, y: y + wave))
                }
                context.stroke(
                    path,
                    with: .color(patternColours[index % patternColours.count].opacity(index.isMultiple(of: 2) ? 0.52 : 0.3)),
                    lineWidth: CGFloat(6 + index % 5)
                )
            }
        }
        .blur(radius: 5)
    }

    private var splatter: some View {
        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: true) { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let scale = min(size.width, size.height)
            let paint = patternColours.first ?? .white
            var random = SeededVinylRandom(seed: seed)

            // Dense tapered paint streaks, thrown radially from beneath the label.
            for index in 0..<68 {
                let sector = CGFloat(index) / 68 * .pi * 2
                let angle = sector + random.cgFloat(in: -0.075...0.075)
                let direction = CGVector(dx: cos(angle), dy: sin(angle))
                let perpendicular = CGVector(dx: -direction.dy, dy: direction.dx)
                let innerRadius = scale * random.cgFloat(in: 0.105...0.19)
                let outerRadius = scale * random.cgFloat(in: index.isMultiple(of: 4) ? 0.39...0.54 : 0.25...0.48)
                let middleRadius = (innerRadius + outerRadius) * random.cgFloat(in: 0.48...0.64)
                let bend = scale * random.cgFloat(in: -0.022...0.022)
                let innerWidth = scale * random.cgFloat(in: 0.007...0.025)
                let middleWidth = innerWidth * random.cgFloat(in: 0.36...0.82)
                let tipWidth = scale * random.cgFloat(in: 0.0008...0.0035)

                func point(radius: CGFloat, sideways: CGFloat = 0) -> CGPoint {
                    CGPoint(
                        x: centre.x + direction.dx * radius + perpendicular.dx * sideways,
                        y: centre.y + direction.dy * radius + perpendicular.dy * sideways
                    )
                }

                let inner = point(radius: innerRadius)
                let middle = point(radius: middleRadius, sideways: bend)
                let tip = point(radius: outerRadius, sideways: bend * 0.35)
                var burst = Path()
                burst.move(to: CGPoint(x: inner.x + perpendicular.dx * innerWidth, y: inner.y + perpendicular.dy * innerWidth))
                burst.addQuadCurve(
                    to: CGPoint(x: middle.x + perpendicular.dx * middleWidth, y: middle.y + perpendicular.dy * middleWidth),
                    control: point(radius: (innerRadius + middleRadius) * 0.52, sideways: bend * 0.65 + innerWidth * 0.35)
                )
                burst.addQuadCurve(
                    to: CGPoint(x: tip.x + perpendicular.dx * tipWidth, y: tip.y + perpendicular.dy * tipWidth),
                    control: point(radius: outerRadius * 0.82, sideways: bend * 1.25 + middleWidth * 0.2)
                )
                burst.addQuadCurve(
                    to: CGPoint(x: middle.x - perpendicular.dx * middleWidth * 0.72, y: middle.y - perpendicular.dy * middleWidth * 0.72),
                    control: point(radius: outerRadius * 0.76, sideways: bend * 0.15 - middleWidth * 0.75)
                )
                burst.addQuadCurve(
                    to: CGPoint(x: inner.x - perpendicular.dx * innerWidth * 0.8, y: inner.y - perpendicular.dy * innerWidth * 0.8),
                    control: point(radius: middleRadius * 0.72, sideways: -innerWidth * 0.65)
                )
                burst.closeSubpath()
                context.fill(burst, with: .color(paint.opacity(random.double(in: 0.72...0.96))))

                if index.isMultiple(of: 3) {
                    let dropRadius = scale * random.cgFloat(in: 0.003...0.011)
                    let dropCentre = point(radius: outerRadius + scale * random.cgFloat(in: 0.004...0.03), sideways: bend)
                    context.fill(
                        Path(ellipseIn: CGRect(x: dropCentre.x - dropRadius, y: dropCentre.y - dropRadius, width: dropRadius * 2.1, height: dropRadius * random.cgFloat(in: 1.2...2.1))),
                        with: .color(paint.opacity(0.9))
                    )
                }
            }

            // Uneven pools merge the separate streaks into a pressed-paint centre.
            for _ in 0..<72 {
                let angle = random.cgFloat(in: 0...(.pi * 2))
                let radius = scale * random.cgFloat(in: 0.10...0.29)
                let diameter = scale * random.cgFloat(in: 0.008...0.052)
                let x = centre.x + cos(angle) * radius
                let y = centre.y + sin(angle) * radius
                let rect = CGRect(
                    x: x - diameter / 2,
                    y: y - diameter * 0.34,
                    width: diameter,
                    height: diameter * random.cgFloat(in: 0.44...1.16)
                )
                context.fill(Path(ellipseIn: rect), with: .color(paint.opacity(random.double(in: 0.58...0.9))))
            }

            // Fine satellite droplets and skips break up the otherwise radial print.
            for _ in 0..<180 {
                let angle = random.cgFloat(in: 0...(.pi * 2))
                let radius = scale * random.cgFloat(in: 0.16...0.53)
                let diameter = scale * random.cgFloat(in: 0.002...0.014)
                let x = centre.x + cos(angle) * radius
                let y = centre.y + sin(angle) * radius
                let rect = CGRect(x: x, y: y, width: diameter, height: diameter * random.cgFloat(in: 0.45...1.4))
                context.fill(Path(ellipseIn: rect), with: .color(paint.opacity(random.double(in: 0.66...0.94))))
            }
        }
    }
}

enum StableVinylSeed {
    static func value(for text: String) -> UInt64 {
        text.utf8.reduce(14_695_981_039_346_656_037) { hash, byte in
            (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
    }
}

private struct SeededVinylRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let value = state &* 2_685_821_657_736_338_717
        let unit = Double(value >> 11) / Double(UInt64.max >> 11)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }

    mutating func cgFloat(in range: ClosedRange<CGFloat>) -> CGFloat {
        CGFloat(double(in: Double(range.lowerBound)...Double(range.upperBound)))
    }
}

private struct TypographyRecordLabel: View {
    let track: PlayerTrack
    let colour: Color

    var body: some View {
        ZStack {
            Circle().fill(colour.opacity(0.92))
            Circle().stroke(.white.opacity(0.24), lineWidth: 1).padding(8)
            VStack(spacing: 4) {
                Text(track.title)
                    .font(.system(size: 11, weight: .black, design: .rounded))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(track.artist.uppercased())
                    .font(.system(size: 5.5, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .opacity(0.75)
            }
            .foregroundStyle(.white)
            .padding(16)
        }
        .clipShape(Circle())
    }
}

extension VinylColourChoice {
    func resolvedColor(for track: PlayerTrack) -> Color {
        switch self {
        case .automatic:
            if let colour = track.artworkColours.first {
                return colour.swiftUIColor
            }
            return track.palette.accent
        case .smoke: return Color(red: 0.27, green: 0.31, blue: 0.36)
        case .ruby: return Color(red: 0.64, green: 0.08, blue: 0.18)
        case .amber: return Color(red: 0.88, green: 0.46, blue: 0.08)
        case .cobalt: return Color(red: 0.08, green: 0.29, blue: 0.72)
        case .violet: return Color(red: 0.43, green: 0.16, blue: 0.72)
        }
    }

    func resolvedPalette(for track: PlayerTrack) -> [Color] {
        if self == .automatic, !track.artworkColours.isEmpty {
            return track.artworkColours.map(\.swiftUIColor)
        }

        let base = resolvedColor(for: track)
        switch self {
        case .automatic: return [base] + track.palette.colors
        case .smoke: return [base, Color(white: 0.72), Color(white: 0.08)]
        case .ruby: return [base, .pink, .orange]
        case .amber: return [base, .yellow, Color(red: 0.46, green: 0.12, blue: 0.04)]
        case .cobalt: return [base, .cyan, .indigo]
        case .violet: return [base, .pink, .indigo]
        }
    }

    func resolvedSplatterPalette(for track: PlayerTrack) -> [Color] {
        guard self == .automatic, let base = track.artworkColours.first else {
            let palette = resolvedPalette(for: track)
            return [palette.first ?? .gray, palette.dropFirst().first ?? .white]
        }

        let accent = track.artworkColours.dropFirst().max { first, second in
            base.colourDistanceSquared(to: first) < base.colourDistanceSquared(to: second)
        } ?? base.contrastingVinylColour
        let usableAccent = base.colourDistanceSquared(to: accent) > 0.075
            ? accent
            : base.contrastingVinylColour
        return [base.swiftUIColor, usableAccent.swiftUIColor]
    }
}

private extension ArtworkColour {
    var swiftUIColor: Color { Color(red: red, green: green, blue: blue) }

    func colourDistanceSquared(to other: ArtworkColour) -> Double {
        let redDifference = red - other.red
        let greenDifference = green - other.green
        let blueDifference = blue - other.blue
        return redDifference * redDifference + greenDifference * greenDifference + blueDifference * blueDifference
    }

    var contrastingVinylColour: ArtworkColour {
        let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        if luminance > 0.5 {
            return ArtworkColour(red: red * 0.2, green: green * 0.2, blue: blue * 0.2)
        }
        return ArtworkColour(
            red: red + (1 - red) * 0.78,
            green: green + (1 - green) * 0.78,
            blue: blue + (1 - blue) * 0.78
        )
    }
}

extension ArtworkPalette {
    var colors: [Color] {
        switch self {
        case .sunset: [.orange, .pink, .purple]
        case .ocean: [.cyan, .blue, .indigo]
        case .violet: [.purple, .indigo, .pink]
        }
    }

    var accent: Color { colors[1] }
}
