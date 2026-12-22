import AppKit
import CoreGraphics
import Observation
import SkyLightWindow
import SwiftUI

/// Puts the full-screen player above the macOS lock screen and handles lock, unlock, hover and preview.
@Observable
@MainActor
final class LockScreenController {
    static let unlockCutoutWidth: CGFloat = 300
    static let unlockCutoutHeight: CGFloat = 180
    static let unlockCornerRadius: CGFloat = 26

    private(set) var isPreviewing = false
    private(set) var isUnlockZoneRevealed = false
    private(set) var isLocked = false
    /// True while the Up Next queue popup is open on the lock screen.
    var isQueuePopupPresented = false
    /// True while the panel is on screen. The lock screen view pauses its animations when false.
    private(set) var isPanelVisible = false
    /// True when the panel sits on the main display, where macOS shows the password field.
    private(set) var isOnPasswordScreen = false

    /// The password cutout and the unlock prompt only show on the main display.
    var showsUnlockCutout: Bool { isLocked && !isPreviewing && isShowing && isOnPasswordScreen }

    @ObservationIgnored private var model: MacAppModel?
    @ObservationIgnored private var contentBuilder: (() -> AnyView)?
    @ObservationIgnored private var panel: LockScreenPanel?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var isShowing = false
    @ObservationIgnored private var delegatedWindowNumber: Int?

    private typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32
    private static let removeWindowsFromSpaces: F_SLSRemoveWindowsFromSpaces? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW) else { return nil }
        guard let symbol = dlsym(handle, "SLSRemoveWindowsFromSpaces") else { return nil }
        return unsafeBitCast(symbol, to: F_SLSRemoveWindowsFromSpaces.self)
    }()

    /// Starts listening for lock and unlock. `content` builds the full-screen player view.
    func start(model: MacAppModel, content: @escaping () -> AnyView) {
        self.model = model
        self.contentBuilder = content
        guard tickTask == nil else { return }
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lockStateChanged(locked: true) }
        }
        center.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lockStateChanged(locked: false) }
        }
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           let locked = session["CGSSessionScreenIsLocked"] as? Bool, locked {
            lockStateChanged(locked: true)
        }
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.2))
                guard let self, !Task.isCancelled else { return }
                self.checkState()
            }
        }
    }

    /// Shows the lock screen player in a normal floating window on the desktop.
    func previewOnDesktop() {
        guard let model, model.hasLockScreenContent, !isLocked else { return }
        if isShowing { hide() }
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = makePanelIfNeeded()
        let width = min(screenFrame.width - 80, 1180)
        let height = min(screenFrame.height - 80, 720)
        let frame = NSRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.midY - height / 2,
            width: width,
            height: height
        )
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.ignoresMouseEvents = false
        panel.setFrame(frame, display: true)
        isPreviewing = true
        isUnlockZoneRevealed = false
        isQueuePopupPresented = false
        isShowing = true
        isPanelVisible = true
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        installPreviewKeyMonitor()
    }

    func stopPreview() {
        guard isPreviewing else { return }
        isPreviewing = false
        removePreviewKeyMonitor()
        hide()
        if isLocked {
            isLocked = Self.screenIsLocked()
            showIfNeeded()
        }
    }

    func revealUnlockZone() {
        guard showsUnlockCutout else { return }
        guard !isUnlockZoneRevealed else { return }
        isQueuePopupPresented = false
        isUnlockZoneRevealed = true
        // Clicks in the cutout must reach the real password field under the panel.
        panel?.ignoresMouseEvents = true
    }

    func hideUnlockZone() {
        guard isUnlockZoneRevealed else { return }
        isUnlockZoneRevealed = false
        if !isPreviewing {
            panel?.ignoresMouseEvents = false
        }
    }

    /// True when a point inside the hosting view (in AppKit bottom-left coordinates) is in the password cutout.
    func shouldPassThrough(appKitPoint point: NSPoint, in size: CGSize) -> Bool {
        guard showsUnlockCutout, isUnlockZoneRevealed else { return false }
        let viewPoint = CGPoint(x: point.x, y: size.height - point.y)
        let cutout = CGRect(
            x: (size.width - Self.unlockCutoutWidth) / 2,
            y: size.height - Self.unlockCutoutHeight,
            width: Self.unlockCutoutWidth,
            height: Self.unlockCutoutHeight
        )
        return cutout.contains(viewPoint)
    }

    // MARK: - Lock state

    private func lockStateChanged(locked: Bool) {
        if locked, isPreviewing {
            isPreviewing = false
            removePreviewKeyMonitor()
            hide()
        }
        isLocked = locked
        if locked {
            isUnlockZoneRevealed = false
            if isShowing { hide() }
            showIfNeeded()
        } else {
            hide()
        }
    }

    private static func screenIsLocked() -> Bool {
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           let locked = session["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        return false
    }

    private func checkState() {
        guard let model else { return }
        if isPreviewing { return }
        if isLocked {
            if model.lockScreenEnabled && model.hasLockScreenContent {
                if !isShowing { showIfNeeded() }
                if isShowing {
                    syncTargetScreen()
                    handleHover()
                }
            } else if isShowing {
                hide()
            }
        } else if isShowing {
            hide()
        }
    }

    private func showIfNeeded() {
        guard isLocked, !isPreviewing, let model, model.lockScreenEnabled, model.hasLockScreenContent else { return }
        let panel = makePanelIfNeeded()
        configureForLockScreen(panel, screen: targetScreen())
        panel.ignoresMouseEvents = false
        isUnlockZoneRevealed = false
        isOnPasswordScreen = Self.panel(panel, isOn: LockScreenDisplays.mainScreen())
        isShowing = true
        isPanelVisible = true
        panel.orderFrontRegardless()
        if delegatedWindowNumber != panel.windowNumber {
            SkyLightOperator.shared.delegateWindow(panel)
            delegatedWindowNumber = panel.windowNumber
        }
    }

    private func hide() {
        isShowing = false
        isPanelVisible = false
        isUnlockZoneRevealed = false
        isQueuePopupPresented = false
        guard let panel else { return }
        removeFromSky(panel)
        panel.ignoresMouseEvents = false
        panel.orderOut(nil)
    }

    private func removeFromSky(_ window: NSPanel) {
        guard let number = delegatedWindowNumber, number == window.windowNumber else { return }
        if let remove = Self.removeWindowsFromSpaces {
            // SLSRemoveWindowsFromSpaces(connection, windows, spaces)
            _ = remove(SkyLightOperator.shared.connection, [number] as CFArray, [SkyLightOperator.shared.space] as CFArray)
        }
        delegatedWindowNumber = nil
    }

    // MARK: - Panel

    /// The display chosen in Settings, or the main display when no choice is set or the
    /// chosen display is not connected.
    private func targetScreen() -> NSScreen? {
        LockScreenDisplays.screen(for: model?.lockScreenDisplayID ?? LockScreenDisplays.mainID)
    }

    private static func panel(_ panel: NSPanel, isOn screen: NSScreen?) -> Bool {
        guard let screen, let screenID = screen.displayID else { return false }
        let panelScreen = panel.screen ?? NSScreen.screens.first { $0.frame == panel.frame }
        return panelScreen?.displayID == screenID
    }

    /// Moves the panel when the chosen display (or the main display) changes while locked,
    /// and turns the password pill off whenever the panel is not on the main display.
    private func syncTargetScreen() {
        guard let panel else { return }
        if let target = targetScreen(), panel.frame != target.frame {
            panel.setFrame(target.frame, display: true)
            isUnlockZoneRevealed = false
            panel.ignoresMouseEvents = false
        }
        let onPasswordScreen = Self.panel(panel, isOn: LockScreenDisplays.mainScreen())
        if onPasswordScreen != isOnPasswordScreen { isOnPasswordScreen = onPasswordScreen }
    }

    private func makePanelIfNeeded() -> LockScreenPanel {
        if let panel { return panel }
        let frame = (targetScreen() ?? NSScreen.main)?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = LockScreenPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        let hosting = LockScreenHostingView(rootView: contentBuilder?() ?? AnyView(EmptyView()))
        hosting.passThroughTest = { [weak self] point, size in
            self?.shouldPassThrough(appKitPoint: point, in: size) ?? false
        }
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    private func configureForLockScreen(_ panel: NSPanel, screen: NSScreen?) {
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let frame = screen?.frame ?? NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.ignoresMouseEvents = false
    }

    // MARK: - Password cutout hover

    private func handleHover() {
        guard let panel, panel.isVisible, showsUnlockCutout else {
            if isUnlockZoneRevealed { hideUnlockZone() }
            return
        }
        let frame = panel.frame
        let mouse = NSEvent.mouseLocation
        let local = CGPoint(x: mouse.x - frame.minX, y: mouse.y - frame.minY)
        let centerX = frame.width / 2
        if isUnlockZoneRevealed {
            let keepOpen = CGRect(
                x: centerX - Self.unlockCutoutWidth / 2 - 24,
                y: 0,
                width: Self.unlockCutoutWidth + 48,
                height: Self.unlockCutoutHeight + 30
            )
            if !keepOpen.contains(local) { hideUnlockZone() }
        } else {
            // The trigger area is a little smaller than the cutout and sits near the bottom.
            let trigger = CGRect(
                x: centerX - Self.unlockCutoutWidth / 2 + 25,
                y: 6,
                width: Self.unlockCutoutWidth - 50,
                height: Self.unlockCutoutHeight / 2
            )
            if trigger.contains(local) { revealUnlockZone() }
        }
    }

    // MARK: - Preview keyboard

    private func installPreviewKeyMonitor() {
        removePreviewKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    guard let self else { return }
                    // Escape closes the Up Next popup first, then the preview.
                    if self.isQueuePopupPresented {
                        self.isQueuePopupPresented = false
                    } else {
                        self.stopPreview()
                    }
                }
                return nil
            }
            return event
        }
    }

    private func removePreviewKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

/// A connected display that the lock screen player can use, or the main display choice.
struct LockScreenDisplay: Identifiable, Equatable {
    let id: UInt32
    let name: String
}

/// Maps the "Lock screen display" setting to screens. The main display is the one with
/// the menu bar in System Settings > Displays, and macOS draws the lock screen password
/// field there. `NSScreen.main` follows whichever window has focus, so it is not used.
@MainActor
enum LockScreenDisplays {
    /// Choice that follows the main display.
    static let mainID: UInt32 = 0

    static func mainScreen() -> NSScreen? {
        let screens = NSScreen.screens
        let primaryID = CGMainDisplayID()
        return screens.first { $0.displayID == primaryID } ?? screens.first
    }

    static func mainDisplayName() -> String? {
        mainScreen()?.localizedName
    }

    /// Picker options: the main display, then every other connected display by name.
    static func connected() -> [LockScreenDisplay] {
        let primaryID = CGMainDisplayID()
        let mainName = mainDisplayName().map { "Main display — \($0)" } ?? "Main display"
        let others = NSScreen.screens.compactMap { screen -> LockScreenDisplay? in
            guard let id = screen.displayID, id != primaryID else { return nil }
            return LockScreenDisplay(id: id, name: screen.localizedName)
        }
        return [LockScreenDisplay(id: mainID, name: mainName)] + others
    }

    /// The screen for a saved choice. Falls back to the main display when the saved
    /// display is not connected.
    static func screen(for choiceID: UInt32) -> NSScreen? {
        if choiceID != mainID, let match = NSScreen.screens.first(where: { $0.displayID == choiceID }) {
            return match
        }
        return mainScreen()
    }

    /// The saved choice, reset to the main display when the chosen display is gone or
    /// has become the main display.
    static func normalized(choiceID: UInt32) -> UInt32 {
        guard choiceID != mainID, choiceID != CGMainDisplayID() else { return mainID }
        return NSScreen.screens.contains { $0.displayID == choiceID } ? choiceID : mainID
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

private final class LockScreenPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class LockScreenHostingView: NSHostingView<AnyView> {
    var passThroughTest: ((NSPoint, CGSize) -> Bool)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passThroughTest?(point, bounds.size) == true { return nil }
        return super.hitTest(point)
    }
}
