import AppKit
import Observation
import QuartzCore
import SwiftUI

@Observable
@MainActor
final class PowerStateMonitor {
    private(set) var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled

    func refresh() {
        isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}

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
    /// Counts each change of the spin state, so views can re-sync their spin animation.
    private(set) var generation = 0

    var targetVelocity: Double { 360 / Self.revolutionDuration }

    /// The date when the current speed change finishes.
    var transitionEnd: Date {
        segment.startDate.addingTimeInterval(segment.duration)
    }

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
        generation += 1

        guard !playing else { return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.decelerationDuration))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.isAnimating = false
            self.generation += 1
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
            maximumRecordAngle: 30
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
            // Starts at the outer groove (about 93% of the record radius), like portrait.
            minimumRecordAngle: 9,
            maximumRecordAngle: 32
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
    let labelOverrideURL: URL?
    let vinylStyle: VinylStyle
    let vinylColourChoice: VinylColourChoice
    let plinthFinish: PlinthFinish
    let isPlaying: Bool
    let isArmOnRecord: Bool
    let rotationController: VinylRotationController
    let isVisible: Bool
    let tonearmGroovePosition: Double
    let onTonearmLanding: (TonearmDestination) -> Void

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
        .accessibilityHint("Press to \(isArmOnRecord ? "pause" : "play")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTonearmLanding(isArmOnRecord ? .rest : .record) }
    }

    private var plinth: some View {
        RoundedRectangle(cornerRadius: 32, style: .continuous)
            .fill(
                LinearGradient(
                    colors: plinthFinish.colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay { RoundedRectangle(cornerRadius: 32).stroke(plinthFinish.trimColour, lineWidth: 1) }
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
                labelOverrideURL: labelOverrideURL,
                rotationController: rotationController,
                isVisible: isVisible,
                reduceMotion: reduceMotion
            )
            .frame(width: recordSize, height: recordSize)

            Color.clear
                .frame(width: recordSize * 0.376, height: recordSize * 0.376)
                .anchorPreference(key: RecordLabelAnchorKey.self, value: .bounds) { $0 }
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
                    Text(isPlaying ? "33 1/3 RPM" : "READY")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(plinthFinish.captionColour)
                }
                Spacer()
                deckScrew
            }
        }
        .padding(18)
    }

    private var deckScrew: some View {
        Circle()
            .fill(plinthFinish.screwColour)
            .frame(width: 9, height: 9)
            .overlay { Rectangle().fill(plinthFinish.screwSlotColour).frame(width: 5, height: 1) }
    }
}

enum VinylLabelStyle: Equatable { case artwork, typography }

enum VinylFlipPolicy {
    static let edgeAngle: Double = 90
    static let liftScale: CGFloat = 1.06
    static let tiltDuration: TimeInterval = 0.16

    static func isEnabled(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
}

struct VinylRecordView: View {
    let track: PlayerTrack
    let fallbackArtworkURL: URL?
    let style: VinylStyle
    let colourChoice: VinylColourChoice
    var labelStyle: VinylLabelStyle = .artwork
    var labelOverrideURL: URL? = nil
    let rotationController: VinylRotationController
    let isVisible: Bool
    let reduceMotion: Bool
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    @State private var shownTrack: PlayerTrack
    @State private var flipAngle: Double = 0
    @State private var flipScale: CGFloat = 1
    @State private var flipTask: Task<Void, Never>?

    init(
        track: PlayerTrack,
        fallbackArtworkURL: URL?,
        style: VinylStyle,
        colourChoice: VinylColourChoice,
        labelStyle: VinylLabelStyle = .artwork,
        labelOverrideURL: URL? = nil,
        rotationController: VinylRotationController,
        isVisible: Bool,
        reduceMotion: Bool
    ) {
        self.track = track
        self.fallbackArtworkURL = fallbackArtworkURL
        self.style = style
        self.colourChoice = colourChoice
        self.labelStyle = labelStyle
        self.labelOverrideURL = labelOverrideURL
        self.rotationController = rotationController
        self.isVisible = isVisible
        self.reduceMotion = reduceMotion
        _shownTrack = State(initialValue: track)
    }

    var body: some View {
        RotatingVinyl(
            isSpinning: isSpinning,
            generation: rotationController.generation,
            controller: rotationController,
            angleAt: angle(at:)
        ) {
            VinylRecordSurface(
                track: shownTrack,
                fallbackArtworkURL: fallbackArtworkURL,
                labelOverrideURL: labelOverrideURL,
                style: style,
                colourChoice: colourChoice,
                labelStyle: labelStyle
            )
            .equatable()
            .environment(artworkStore)
            .environment(\.displayScale, displayScale)
        }
        .rotation3DEffect(.degrees(flipAngle), axis: (x: 1, y: 0, z: 0), anchor: .center, perspective: 0.35)
        .scaleEffect(flipScale)
        .onChange(of: track.id) { _, _ in flipRecord() }
        .onDisappear {
            flipTask?.cancel()
            flipTask = nil
            flipAngle = 0
            flipScale = 1
            shownTrack = track
        }
    }

    // The spin runs on the render server as a Core Animation, so it stays smooth even
    // when the main thread is busy with polling, artwork or lyrics.
    private var isSpinning: Bool {
        !reduceMotion && isVisible && rotationController.isAnimating
    }

    private func angle(at date: Date) -> Double {
        reduceMotion ? 0 : rotationController.angle(at: date)
    }

    // Tips the old record to its edge, swaps in the new one, then settles it back down.
    private func flipRecord() {
        guard VinylFlipPolicy.isEnabled(reduceMotion: reduceMotion) else {
            shownTrack = track
            return
        }
        flipTask?.cancel()
        flipAngle = 0
        flipScale = 1
        withAnimation(.easeIn(duration: VinylFlipPolicy.tiltDuration)) {
            flipAngle = VinylFlipPolicy.edgeAngle
            flipScale = VinylFlipPolicy.liftScale
        }
        flipTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(VinylFlipPolicy.tiltDuration))
            guard !Task.isCancelled else { return }
            flipAngle = -VinylFlipPolicy.edgeAngle
            shownTrack = track
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                flipAngle = 0
                flipScale = 1
            }
        }
    }

}

/// Spins its content with Core Animation on the render server.
/// SwiftUI's `TimelineView` redraws on the main thread on macOS, and a display link
/// still steps on the main thread, so the record stutters whenever the app is busy.
/// Core Animation animates the record layer on its own, in step with the display.
private struct RotatingVinyl<Content: View>: NSViewRepresentable {
    let isSpinning: Bool
    let generation: Int
    let controller: VinylRotationController
    let angleAt: (Date) -> Double
    let content: Content

    init(
        isSpinning: Bool,
        generation: Int,
        controller: VinylRotationController,
        angleAt: @escaping (Date) -> Double,
        @ViewBuilder content: () -> Content
    ) {
        self.isSpinning = isSpinning
        self.generation = generation
        self.controller = controller
        self.angleAt = angleAt
        self.content = content()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> RotatingVinylView {
        let view = RotatingVinylView(content: AnyView(content))
        let coordinator = context.coordinator
        context.coordinator.view = view
        view.onWindowChange = { [weak coordinator] in coordinator?.viewDidMoveToWindow() }
        view.onLayout = { [weak coordinator] in coordinator?.layoutChanged() }
        context.coordinator.update(
            isSpinning: isSpinning,
            generation: generation,
            controller: controller,
            angleAt: angleAt
        )
        return view
    }

    func updateNSView(_ nsView: RotatingVinylView, context: Context) {
        nsView.setContent(AnyView(content))
        context.coordinator.view = nsView
        context.coordinator.update(
            isSpinning: isSpinning,
            generation: generation,
            controller: controller,
            angleAt: angleAt
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RotatingVinylView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    static func dismantleNSView(_ nsView: RotatingVinylView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var view: RotatingVinylView?
        private var controller: VinylRotationController?
        private var angleAt: ((Date) -> Double)?
        private var isSpinning = false
        private var generation = 0
        private var appliedKey: AppliedKey?
        private var appliedSize: CGSize = .zero

        // Workaround for a Swift 6.3 optimizer crash (swiftlang/swift#87462): with
        // MainActor default isolation, the synthesized deinit of this class inside
        // the generic RotatingVinyl crashes the compiler in Release builds. An
        // explicit unoptimized deinit avoids it. Remove it once CI uses Xcode 27
        // (Swift 6.4), which has the fix.
        @_optimize(none)
        deinit {}

        private struct AppliedKey: Equatable {
            let isSpinning: Bool
            let generation: Int
        }

        func update(
            isSpinning: Bool,
            generation: Int,
            controller: VinylRotationController,
            angleAt: @escaping (Date) -> Double
        ) {
            self.isSpinning = isSpinning
            self.generation = generation
            self.controller = controller
            self.angleAt = angleAt
            sync()
        }

        /// The layer keeps its animation when the view moves to a new window, but the
        /// view is asked to re-sync so a rebuilt layer gets its spin back.
        func viewDidMoveToWindow() {
            appliedKey = nil
            appliedSize = .zero
            sync()
        }

        func layoutChanged() {
            guard let view, view.bounds.size != appliedSize else { return }
            appliedKey = nil
            sync()
        }

        func stop() {
            view?.stopSpin()
            appliedKey = nil
        }

        private func sync() {
            guard let view, let controller, let angleAt else { return }
            let key = AppliedKey(isSpinning: isSpinning, generation: generation)
            guard key != appliedKey || view.bounds.size != appliedSize else { return }
            appliedKey = key
            appliedSize = view.bounds.size
            let now = Date()
            view.spin(
                isSpinning: isSpinning,
                baseDegrees: angleAt(now),
                controller: controller,
                now: now
            )
        }
    }
}

/// Hosts the record surface and animates a separate rotor layer, so SwiftUI never has
/// to redraw the record for each frame of the spin.
private final class RotatingVinylView: NSView {
    private let rotor = NSView()
    private let hosting: NSHostingView<AnyView>
    var onWindowChange: (() -> Void)?
    var onLayout: (() -> Void)?

    init(content: AnyView) {
        hosting = NSHostingView(rootView: content)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        rotor.wantsLayer = true
        rotor.layer?.backgroundColor = NSColor.clear.cgColor
        rotor.autoresizingMask = [.width, .height]
        hosting.autoresizingMask = [.width, .height]
        addSubview(rotor)
        rotor.addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?()
    }

    override func layout() {
        super.layout()
        rotor.frame = bounds
        hosting.frame = rotor.bounds
        onLayout?()
    }

    func setContent(_ content: AnyView) {
        hosting.rootView = content
    }

    /// Removes any spin and leaves the record at its static angle.
    func stopSpin() {
        guard let layer = rotor.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.rampKey)
        layer.removeAnimation(forKey: Self.loopKey)
        CATransaction.commit()
    }

    /// Sets the record to `baseDegrees` clockwise, then adds render-server animations
    /// that follow the rotation controller: a sampled speed change, then a steady loop
    /// that turns without end. The loop is added last, so it takes over from the speed
    /// change the moment it starts and never replays it.
    func spin(isSpinning: Bool, baseDegrees: Double, controller: VinylRotationController, now: Date) {
        guard let layer = rotor.layer else { return }
        let centre = CGPoint(x: rotor.bounds.midX, y: rotor.bounds.midY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.rampKey)
        layer.removeAnimation(forKey: Self.loopKey)
        layer.setAffineTransform(Self.affineTransform(clockwiseDegrees: baseDegrees, centre: centre))
        CATransaction.commit()

        guard isSpinning else { return }
        let layerNow = layer.convertTime(CACurrentMediaTime(), from: nil)
        let transition = max(controller.transitionEnd.timeIntervalSince(now), 0)
        let rampDeltas = transition > 0.0005
            ? Self.clockwiseDeltas(controller: controller, from: now, duration: transition)
            : [0]
        if transition > 0.0005 {
            let ramp = Self.rampAnimation(
                deltas: rampDeltas,
                baseDegrees: baseDegrees,
                duration: transition,
                centre: centre
            )
            ramp.beginTime = layerNow
            layer.add(ramp, forKey: Self.rampKey)
        }
        if controller.targetIsPlaying {
            let loop = Self.loopAnimation(
                startDegrees: baseDegrees + (rampDeltas.last ?? 0),
                centre: centre
            )
            loop.beginTime = layerNow + transition
            layer.add(loop, forKey: Self.loopKey)
        }
    }

    private static let rampKey = "spin.ramp"
    private static let loopKey = "spin.loop"
    /// Degrees between keyframes once the record spins at full speed. Small enough
    /// that the straight interpolation between two keyframes stays on the circle.
    private static let steadyStepDegrees: Double = 3
    private static let sampleInterval: TimeInterval = 1.0 / 60.0

    /// AppKit owns the layer's anchor point and position, so the rotation around the
    /// record's centre is built into the transform itself. Positive degrees turn
    /// clockwise, like SwiftUI's `rotationEffect`.
    private static func affineTransform(clockwiseDegrees degrees: Double, centre: CGPoint) -> CGAffineTransform {
        let radians = CGFloat(degrees) * .pi / 180
        return CGAffineTransform(translationX: centre.x, y: centre.y)
            .rotated(by: -radians)
            .translatedBy(x: -centre.x, y: -centre.y)
    }

    /// Follows one speed change from the controller and holds the final angle.
    private static func rampAnimation(
        deltas: [Double],
        baseDegrees: Double,
        duration: TimeInterval,
        centre: CGPoint
    ) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "transform")
        let steps = max(deltas.count - 1, 1)
        animation.values = deltas.map { delta in
            NSValue(caTransform3D: CATransform3DMakeAffineTransform(
                affineTransform(clockwiseDegrees: baseDegrees + delta, centre: centre)
            ))
        }
        animation.keyTimes = deltas.indices.map { NSNumber(value: Double($0) / Double(steps)) }
        animation.calculationMode = .linear
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.duration = duration
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// One full turn that repeats forever. The first and last keyframes are the same
    /// angle, so the loop joins without a jump and keeps a constant speed.
    private static func loopAnimation(startDegrees: Double, centre: CGPoint) -> CAKeyframeAnimation {
        let steps = max(1, Int((360 / steadyStepDegrees).rounded()))
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0...steps).map { index in
            let degrees = startDegrees + 360 * Double(index) / Double(steps)
            return NSValue(caTransform3D: CATransform3DMakeAffineTransform(
                affineTransform(clockwiseDegrees: degrees, centre: centre)
            ))
        }
        animation.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        animation.calculationMode = .linear
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.duration = VinylRotationController.revolutionDuration
        animation.repeatCount = .infinity
        return animation
    }

    /// Samples the controller through the speed change and returns clockwise degrees
    /// relative to the start, unwrapped so the rotation never turns back at 360°.
    private static func clockwiseDeltas(
        controller: VinylRotationController,
        from start: Date,
        duration: TimeInterval
    ) -> [Double] {
        let samples = max(1, Int((duration / sampleInterval).rounded(.up)))
        var previous = controller.angle(at: start)
        var total = 0.0
        var deltas: [Double] = [0]
        for index in 1...samples {
            let time = duration * Double(index) / Double(samples)
            let angle = controller.angle(at: start.addingTimeInterval(time))
            var change = angle - previous
            if change > 180 { change -= 360 } else if change < -180 { change += 360 }
            total += change
            previous = angle
            deltas.append(total)
        }
        return deltas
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
    let labelOverrideURL: URL?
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
        labelStyle: VinylLabelStyle = .artwork,
        labelOverrideURL: URL? = nil
    ) {
        trackID = track.id
        title = track.title
        artist = track.artist
        album = track.album
        artworkIdentifier = track.artworkIdentifier
        artworkURL = track.artworkURL
        self.fallbackArtworkURL = fallbackArtworkURL
        self.labelOverrideURL = labelOverrideURL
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
    let labelOverrideURL: URL?
    let style: VinylStyle
    let colourChoice: VinylColourChoice
    let labelStyle: VinylLabelStyle

    private var renderKey: VinylRenderKey {
        VinylRenderKey(
            track: track,
            fallbackArtworkURL: fallbackArtworkURL,
            style: style,
            colourChoice: colourChoice,
            labelStyle: labelStyle,
            labelOverrideURL: labelOverrideURL
        )
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.renderKey == rhs.renderKey
    }

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let labelSize = size * 0.376
            let spindleSize = size * 0.031

            ZStack {
                VinylSurface(
                    style: style,
                    colours: colourChoice.resolvedSurfacePalette(for: track, style: style),
                    seed: StableVinylSeed.value(for: track.artworkIdentifier ?? track.id)
                )

                ForEach(1..<13) { groove in
                    Circle()
                        .stroke(.white.opacity(groove.isMultiple(of: 3) ? 0.10 : 0.04), lineWidth: max(0.6, size * 0.0024))
                        .padding(CGFloat(groove) * size * 0.0198)
                }

                RecordLabelSlot(
                    track: track,
                    fallbackArtworkURL: fallbackArtworkURL,
                    labelOverrideURL: labelOverrideURL,
                    colourChoice: colourChoice,
                    labelStyle: labelStyle,
                    diameter: labelSize
                )

                Circle().fill(.black).frame(width: spindleSize, height: spindleSize)
                    .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: max(0.8, size * 0.0035)))
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(.white.opacity(style == .translucent ? 0.28 : 0.12), lineWidth: max(1, size * 0.0035)))
            .drawingGroup(opaque: false, colorMode: .linear)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct RecordLabelSlot: View {
    let track: PlayerTrack
    let fallbackArtworkURL: URL?
    let labelOverrideURL: URL?
    let colourChoice: VinylColourChoice
    let labelStyle: VinylLabelStyle
    let diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            label
                .id(labelKey)
                .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: labelKey)
    }

    @ViewBuilder private var label: some View {
        switch labelStyle {
        case .artwork:
            TrackArtworkView(track: track, fallbackURL: fallbackArtworkURL, preferredURL: labelOverrideURL)
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .overlay(Circle().stroke(.white.opacity(0.24), lineWidth: max(0.8, diameter * 0.009)))
        case .typography:
            TypographyRecordLabel(track: track, colour: colourChoice.resolvedColor(for: track), diameter: diameter)
                .frame(width: diameter, height: diameter)
        }
    }

    private var labelKey: String {
        let mode = labelStyle == .typography ? "type:\(colourChoice.rawValue)" : "art"
        return "\(track.id)|\(track.title)|\(track.artist)|\(mode)|\(track.artworkIdentifier ?? "")|\(labelOverrideURL?.absoluteString ?? "")"
    }
}

struct TrackArtworkView: View {
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    let track: PlayerTrack
    let fallbackURL: URL?
    var preferredURL: URL? = nil
    @State private var image: NSImage?
    @State private var displayedImageKey = ""
    @State private var activeRequestKey = ""

    var body: some View {
        GeometryReader { proxy in
            let isTiny = proxy.size.width < 48
            ZStack {
                LinearGradient(colors: track.palette.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                if isTiny {
                    Image(systemName: "music.note")
                        .font(.system(size: max(6, proxy.size.width * 0.34)))
                        .foregroundStyle(.white.opacity(0.9))
                        .opacity(image == nil ? 1 : 0)
                } else {
                    fallback.opacity(image == nil ? 1 : 0)
                }

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .id(displayedImageKey)
                        .transition(.opacity)
                } else if hasArtworkSource {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(isTiny ? 0.5 : 1)
                }
            }
            .clipped()
            .task(id: requestKey(for: proxy.size)) {
                await loadArtwork(targetSize: proxy.size)
            }
        }
    }

    private var sourceKey: String {
        if let preferredURL { return "url:\(preferredURL.absoluteString)" }
        if track.artworkData != nil {
            return "data:\(track.artworkIdentifier ?? track.id):\(track.artworkData?.count ?? 0)"
        }
        return "url:\((track.artworkURL ?? fallbackURL)?.absoluteString ?? "fallback")"
    }

    private var hasArtworkSource: Bool {
        preferredURL != nil || track.artworkData != nil || track.artworkURL != nil || fallbackURL != nil
    }

    private func requestKey(for targetSize: CGSize) -> String {
        let pixels = Int((max(targetSize.width, targetSize.height) * displayScale).rounded())
        return "\(sourceKey)#\(pixels)"
    }

    private func loadArtwork(targetSize: CGSize) async {
        let requestKey = requestKey(for: targetSize)
        activeRequestKey = requestKey

        let loadedImage: NSImage?
        if let preferredURL {
            loadedImage = await artworkStore.image(for: preferredURL, targetSize: targetSize, scale: displayScale)
        } else if let data = track.artworkData {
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
    let onLanding: (TonearmDestination) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragAngle: Double?
    @State private var isLifted = false
    @State private var liftTask: Task<Void, Never>?

    var body: some View {
        arm
            .frame(width: geometry.size * 0.18, height: geometry.armLength, alignment: .top)
            .rotationEffect(.degrees(displayAngle), anchor: .top)
            .scaleEffect(isRaised ? 1.045 : 1, anchor: .top)
            .shadow(color: .black.opacity(isRaised ? 0.5 : 0.2), radius: isRaised ? 12 : 4, y: isRaised ? 10 : 3)
            .position(x: geometry.pivot.x, y: geometry.pivot.y + geometry.armLength / 2)
            .contentShape(Rectangle())
            .gesture(dragGesture)
            .animation(.spring(response: 0.55, dampingFraction: 0.76), value: displayAngle)
            .animation(.easeOut(duration: 0.16), value: dragAngle != nil)
            .onChange(of: isOnRecord) { _, _ in liftAndDrop() }
            .onChange(of: groovePosition) { oldValue, newValue in
                if isOnRecord, newValue < oldValue - 0.2 { liftAndDrop() }
            }
            .onDisappear { liftTask?.cancel() }
            .accessibilityLabel("Tonearm")
            .accessibilityValue(isOnRecord ? "On record" : "At rest")
            .accessibilityHint("Press to \(isOnRecord ? "pause" : "play")")
            .accessibilityAction { land(isOnRecord ? .rest : .record) }
            .frame(width: geometry.size, height: geometry.size)
            .coordinateSpace(.named("tonearm-\(geometry.size)"))
    }

    private var isRaised: Bool { !reduceMotion && (dragAngle != nil || isLifted) }

    private func liftAndDrop() {
        guard !reduceMotion else { return }
        liftTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) { isLifted = true }
        liftTask = Task {
            try? await Task.sleep(for: .seconds(0.38))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { isLifted = false }
        }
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
            }
            .onEnded { value in
                let distance = hypot(value.translation.width, value.translation.height)
                guard distance >= 5 else {
                    land(isOnRecord ? .rest : .record)
                    return
                }
                let destination = geometry.destination(for: value.location)
                land(destination)
            }
    }

    private var displayAngle: Double {
        if let dragAngle { return dragAngle }
        return isOnRecord ? geometry.recordAngle(for: groovePosition) : geometry.restAngle
    }

    private func land(_ destination: TonearmDestination) {
        dragAngle = nil
        liftAndDrop()
        onLanding(destination)
    }
}

struct VinylSurface: View {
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
            let paints = patternColours.isEmpty ? [Color.white] : patternColours
            let primaryPaint = paints[0]
            let secondaryPaint = paints.count > 1 ? paints[1] : primaryPaint
            let isCompact = scale < 70
            let streakCount = isCompact ? 36 : 68
            let poolBlobCount = isCompact ? 26 : (scale < 200 ? 46 : 72)
            let dropletCount = isCompact ? 60 : (scale < 200 ? 110 : 180)
            let grainCount = isCompact ? 24 : 64
            var random = SeededVinylRandom(seed: seed)

            func ellipsePath(centre: CGPoint, angle: CGFloat, along: CGFloat, across: CGFloat) -> Path {
                let direction = CGVector(dx: cos(angle), dy: sin(angle))
                let perpendicular = CGVector(dx: -direction.dy, dy: direction.dx)
                var path = Path()
                let steps = 14
                for step in 0...steps {
                    let t = CGFloat(step) / CGFloat(steps) * .pi * 2
                    let a = cos(t) * along
                    let b = sin(t) * across
                    let p = CGPoint(
                        x: centre.x + direction.dx * a + perpendicular.dx * b,
                        y: centre.y + direction.dy * a + perpendicular.dy * b
                    )
                    if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
                return path
            }

            // Dense tapered paint streaks, kept as an even sunburst thrown from beneath the label.
            for index in 0..<streakCount {
                let sector = CGFloat(index) / CGFloat(streakCount) * .pi * 2
                let angle = sector + random.cgFloat(in: -0.07...0.07)
                let direction = CGVector(dx: cos(angle), dy: sin(angle))
                let perpendicular = CGVector(dx: -direction.dy, dy: direction.dx)
                let paint = index.isMultiple(of: 3) ? secondaryPaint : primaryPaint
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

                func burst(inner iw: CGFloat, middle mw: CGFloat, tip tw: CGFloat, along: CGFloat = 0, side: CGFloat = 0) -> Path {
                    func p(_ radius: CGFloat, _ sideways: CGFloat = 0) -> CGPoint {
                        point(radius: radius + along, sideways: sideways + side)
                    }
                    var path = Path()
                    path.move(to: p(innerRadius, iw))
                    path.addQuadCurve(
                        to: p(middleRadius, bend + mw),
                        control: p((innerRadius + middleRadius) * 0.52, bend * 0.65 + iw * 0.35)
                    )
                    path.addQuadCurve(
                        to: p(outerRadius, bend * 0.35 + tw),
                        control: p(outerRadius * 0.82, bend * 1.25 + mw * 0.2)
                    )
                    path.addQuadCurve(
                        to: p(middleRadius, bend - mw * 0.72),
                        control: p(outerRadius * 0.76, bend * 0.15 - mw * 0.75)
                    )
                    path.addQuadCurve(
                        to: p(innerRadius, -iw * 0.8),
                        control: p(middleRadius * 0.72, -iw * 0.65)
                    )
                    path.closeSubpath()
                    return path
                }

                let thickness = scale * 0.0024
                // Soft shadow under the paint gives each streak thickness.
                context.fill(
                    burst(inner: innerWidth * 1.16, middle: middleWidth * 1.16, tip: tipWidth * 1.16, along: thickness),
                    with: .color(.black.opacity(0.24))
                )
                context.fill(
                    burst(inner: innerWidth, middle: middleWidth, tip: tipWidth),
                    with: .color(paint.opacity(random.double(in: 0.78...0.96)))
                )
                // A narrow sheen along one edge reads as wet paint.
                context.fill(
                    burst(inner: innerWidth * 0.26, middle: middleWidth * 0.26, tip: tipWidth * 0.3, along: -thickness * 0.2, side: innerWidth * 0.42),
                    with: .color(.white.opacity(0.18))
                )

                if index.isMultiple(of: 3) {
                    let dropRadius = scale * random.cgFloat(in: 0.0035...0.011)
                    let gap = scale * random.cgFloat(in: 0.004...0.032)
                    let dropEdge = outerRadius + gap + dropRadius * 2
                    // Keep each drop inside the record edge instead of clipping it.
                    if dropEdge < scale * 0.492 {
                        let dropCentre = point(radius: outerRadius + gap + dropRadius, sideways: bend * 0.35)
                        let tailLength = dropRadius * random.cgFloat(in: 2.2...4.6)
                        var drop = ellipsePath(centre: dropCentre, angle: angle, along: dropRadius * 1.4, across: dropRadius * 0.8)
                        let tailBaseRadius = outerRadius + gap + dropRadius * 0.2
                        drop.move(to: point(radius: tailBaseRadius, sideways: bend * 0.35 + dropRadius * 0.55))
                        drop.addLine(to: point(radius: outerRadius + gap - tailLength, sideways: bend * 0.35))
                        drop.addLine(to: point(radius: tailBaseRadius, sideways: bend * 0.35 - dropRadius * 0.55))
                        drop.closeSubpath()
                        context.fill(drop, with: .color(paint.opacity(0.94)))
                    }
                }
            }

            // Uneven pools merge the streaks into a pressed-paint centre. Each layer is one fill,
            // so overlapping blobs never darken each other.
            var primaryPools = Path()
            var secondaryPools = Path()
            for blobIndex in 0..<poolBlobCount {
                let angle = random.cgFloat(in: 0 ... (.pi * 2))
                let radius = scale * random.cgFloat(in: 0.10...0.29)
                let diameter = scale * random.cgFloat(in: 0.014...0.058)
                let blobCentre = CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius)
                let blob = ellipsePath(
                    centre: blobCentre,
                    angle: random.cgFloat(in: 0 ... (.pi * 2)),
                    along: diameter * random.cgFloat(in: 0.55...0.9),
                    across: diameter * random.cgFloat(in: 0.24...0.58)
                )
                if blobIndex.isMultiple(of: 5) {
                    secondaryPools.addPath(blob)
                } else {
                    primaryPools.addPath(blob)
                }
            }
            context.fill(primaryPools, with: .color(primaryPaint.opacity(0.92)))
            context.fill(secondaryPools, with: .color(secondaryPaint.opacity(0.88)))

            // Fine satellite droplets and skips break up the otherwise radial print.
            var primaryDroplets = Path()
            var secondaryDroplets = Path()
            for dropletIndex in 0..<dropletCount {
                let angle = random.cgFloat(in: 0 ... (.pi * 2))
                let radius = scale * random.cgFloat(in: 0.16...0.53)
                let diameter = scale * random.cgFloat(in: 0.002...0.014)
                let dropCentre = CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius)
                let drop = ellipsePath(
                    centre: dropCentre,
                    angle: angle,
                    along: diameter * random.cgFloat(in: 0.55...0.95),
                    across: diameter * random.cgFloat(in: 0.22...0.5)
                )
                if dropletIndex.isMultiple(of: 4) {
                    secondaryDroplets.addPath(drop)
                } else {
                    primaryDroplets.addPath(drop)
                }
            }
            context.fill(primaryDroplets, with: .color(primaryPaint.opacity(0.92)))
            context.fill(secondaryDroplets, with: .color(secondaryPaint.opacity(0.9)))

            // Fine grain gives the paint a little texture.
            var lightGrain = Path()
            var darkGrain = Path()
            for grainIndex in 0..<grainCount {
                let angle = random.cgFloat(in: 0 ... (.pi * 2))
                let radius = scale * random.cgFloat(in: 0.10...0.47)
                let diameter = scale * random.cgFloat(in: 0.0015...0.0045)
                let grainCentre = CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius)
                let grain = Path(ellipseIn: CGRect(x: grainCentre.x - diameter / 2, y: grainCentre.y - diameter / 2, width: diameter, height: diameter))
                if grainIndex.isMultiple(of: 2) {
                    lightGrain.addPath(grain)
                } else {
                    darkGrain.addPath(grain)
                }
            }
            context.fill(lightGrain, with: .color(.white.opacity(0.16)))
            context.fill(darkGrain, with: .color(.black.opacity(0.16)))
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
    let diameter: CGFloat

    var body: some View {
        let scale = diameter / 108
        ZStack {
            Circle().fill(colour.opacity(0.92))
            Circle().stroke(.white.opacity(0.24), lineWidth: max(0.6, scale)).padding(8 * scale)
            VStack(spacing: 4 * scale) {
                Text(track.title)
                    .font(.system(size: 11 * scale, weight: .black, design: .rounded))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(track.artist.uppercased())
                    .font(.system(size: 5.5 * scale, weight: .bold, design: .rounded))
                    .tracking(0.8 * scale)
                    .opacity(0.75)
            }
            .foregroundStyle(.white)
            .padding(16 * scale)
        }
        .clipShape(Circle())
    }
}

extension VinylColourChoice {
    func resolvedSurfacePalette(for track: PlayerTrack, style: VinylStyle) -> [Color] {
        style == .splatter ? resolvedSplatterPalette(for: track) : resolvedPalette(for: track)
    }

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
            if palette.count >= 3 { return Array(palette.prefix(3)) }
            let baseColor = palette.first ?? .gray
            let accent = palette.dropFirst().first ?? .white
            return [baseColor, accent, accent.opacity(0.7)]
        }

        let candidate = track.artworkColours.dropFirst().max { first, second in
            base.colourDistanceSquared(to: first) < base.colourDistanceSquared(to: second)
        } ?? base.contrastingVinylColour
        let accent = base.colourDistanceSquared(to: candidate) > 0.075
            ? candidate
            : base.contrastingVinylColour
        return [base.swiftUIColor, accent.swiftUIColor, accent.companionTone.swiftUIColor]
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

    // A second paint tone that is clearly lighter or darker than the accent.
    var companionTone: ArtworkColour {
        let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        if luminance > 0.55 {
            return ArtworkColour(red: red * 0.55, green: green * 0.55, blue: blue * 0.55)
        }
        return ArtworkColour(
            red: red + (1 - red) * 0.55,
            green: green + (1 - green) * 0.55,
            blue: blue + (1 - blue) * 0.55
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

extension PlinthFinish {
    var colors: [Color] {
        switch self {
        case .midnight: [Color(red: 0.20, green: 0.17, blue: 0.19), Color(red: 0.105, green: 0.09, blue: 0.11)]
        case .walnut: [Color(red: 0.46, green: 0.30, blue: 0.18), Color(red: 0.25, green: 0.15, blue: 0.09)]
        case .cream: [Color(red: 0.94, green: 0.90, blue: 0.82), Color(red: 0.80, green: 0.74, blue: 0.63)]
        case .crimson: [Color(red: 0.60, green: 0.13, blue: 0.16), Color(red: 0.35, green: 0.07, blue: 0.10)]
        }
    }

    var trimColour: Color { self == .cream ? .black.opacity(0.14) : .white.opacity(0.10) }
    var screwColour: Color { self == .cream ? Color(white: 0.64) : Color(white: 0.22) }
    var screwSlotColour: Color { self == .cream ? .black.opacity(0.35) : .black.opacity(0.55) }
    var captionColour: Color { self == .cream ? Color(white: 0.34) : Color(white: 0.76) }
}

struct RecordLabelAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
