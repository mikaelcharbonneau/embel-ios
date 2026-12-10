import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// A surface that opens over the page from one side (the iPad sidebar as a drawer, "the brand so
// far" over a conversation) and follows the finger.
//
// While a finger is down the surface is the finger: it moves point for point, with no easing, and
// resists softly when pulled past open. When the finger lifts, a spring that starts at the
// finger's speed carries it to open or closed, whichever the movement was heading for, so a short
// flick closes it as well as a long drag. A finger can catch it again while it settles, and it
// carries on from where it is on screen. The dimmed page behind fades with the same value, so the
// two never drift apart. Opened or closed by a button, it runs the same spring from rest.

/// Where a `SideDrawer` is between open and closed, and what moves it there. A drawer makes its
/// own; share one to let another view move the drawer too (the iPad's icon rail pulls the sidebar out).
@MainActor
@Observable
final class DrawerDrive {
    /// 0 when fully open, 1 when fully closed; a little under 0 while pulled past open.
    fileprivate(set) var closed: CGFloat = 1
    /// A finger is moving the surface, or it is still settling: it can be caught.
    fileprivate(set) var moving = false

    /// The surface's width: how far it travels.
    @ObservationIgnored fileprivate var width: CGFloat = 0
    /// `closed` as drawn right now, mid-settle included. Written by the view as it draws.
    @ObservationIgnored fileprivate var shown: CGFloat = 1
    /// Sets the drawer's open state where it is kept.
    @ObservationIgnored fileprivate var commit: (Bool) -> Void = { _ in }
    @ObservationIgnored fileprivate var reduceMotion = false
    /// `shown` when the finger came down.
    @ObservationIgnored private var grabbed: CGFloat = 1
    /// Where it is going, or rests.
    @ObservationIgnored private var open = false
    /// Counts settles, so an earlier one ending does not mark a later one finished.
    @ObservationIgnored private var settles = 0

    /// Puts the drawer where its state says, with no movement (its first appearance).
    fileprivate func rest(open: Bool) {
        self.open = open
        settles += 1
        moving = false
        place(open ? 0 : 1)
    }

    /// The open state changed somewhere else (a button, a row chosen): go there from rest.
    fileprivate func follow(open: Bool) {
        guard open != self.open else { return }
        settle(open: open, velocity: 0)
    }

    /// A finger took hold. Whatever was moving stops where it is on screen.
    func grab() {
        grabbed = min(max(shown, 0), 1)
        settles += 1
        moving = true
        place(grabbed)
    }

    /// The finger moved `distance` points towards closed since it took hold (negative towards open).
    func drag(by distance: CGFloat) {
        guard width > 0 else { return }
        let raw = grabbed + distance / width
        // Past open there is nothing more to show: it gives a little, and less the further it is pulled.
        place(raw < 0 ? -Self.rubberBand(-raw * width, over: width) / width : min(raw, 1))
    }

    /// The finger lifted, moving at `velocity` points a second towards closed. The drawer goes
    /// where that movement would have carried it.
    func release(velocity: CGFloat) {
        guard width > 0 else { return settle(open: open, velocity: 0) }
        let landing = closed * width + Self.projected(velocity)
        settle(open: landing < width / 2, velocity: velocity)
    }

    /// The system took the touch away: back to where it was.
    func cancel() {
        settle(open: open, velocity: 0)
    }

    private func place(_ value: CGFloat) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { closed = value }
    }

    private func settle(open: Bool, velocity: CGFloat) {
        self.open = open
        let goal: CGFloat = open ? 0 : 1
        let distance = (goal - closed) * width
        settles += 1
        let run = settles
        moving = true
        let animation: Animation
        if reduceMotion {
            // No spring and nothing carried over from the finger: a short, plain move.
            animation = .easeOut(duration: 0.2)
        } else {
            // The spring starts at the finger's speed, as a share of the way left to go, so there is
            // no seam between dragging and settling. No bounce: the surface is fixed to the edge.
            let speed = abs(distance) > 1 ? min(max(velocity / distance, -30), 30) : 0
            animation = .interpolatingSpring(duration: 0.35, bounce: 0, initialVelocity: speed)
        }
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            closed = goal
        } completion: { [weak self] in
            Task { @MainActor in
                guard let self, self.settles == run else { return }
                self.moving = false
            }
        }
        commit(open)
    }

    /// The sign of a sideways movement that closes a drawer on `edge`: leftwards for the leading side.
    nonisolated static func closingDirection(edge: HorizontalEdge, layoutDirection: LayoutDirection) -> CGFloat {
        (edge == .leading) == (layoutDirection == .leftToRight) ? -1 : 1
    }

    /// How far a movement at `velocity` travels before it stops, as scrolling does.
    private static func projected(_ velocity: CGFloat, deceleration: CGFloat = 0.998) -> CGFloat {
        velocity / 1000 * deceleration / (1 - deceleration)
    }

    private static func rubberBand(_ overshoot: CGFloat, over dimension: CGFloat, constant: CGFloat = 0.55) -> CGFloat {
        overshoot * dimension * constant / (dimension + constant * abs(overshoot))
    }
}

/// A surface over the page, opening from the leading or trailing side, with the page dimmed
/// behind it. Tapping the dimmed part closes it; so does dragging the surface or the dimmed part
/// away. It stays in the view tree while closed, off screen and out of reach, so it has no
/// appearing to wait for when a finger pulls it out.
struct SideDrawer<Surface: View>: View {
    @Binding var isOpen: Bool
    var edge: HorizontalEdge = .leading
    /// The surface's own colour, continued past its outer side so the page does not show there
    /// when the surface is pulled past open.
    var backing: Color = Tokens.Palette.bgPaper
    /// The safe-area sides the dimming and the backing run into.
    var bleed: Edge.Set = .all
    /// What VoiceOver calls the dimmed part: "Close sidebar".
    let closeLabel: String
    var drive: DrawerDrive?
    @ViewBuilder var surface: Surface

    @State private var ownDrive = DrawerDrive()
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    private static var overpull: CGFloat { 320 }

    var body: some View {
        let motion = drive ?? ownDrive
        let direction = DrawerDrive.closingDirection(edge: edge, layoutDirection: layoutDirection)
        ZStack(alignment: edge == .leading ? .leading : .trailing) {
            Button { isOpen = false } label: {
                Tokens.Palette.text.opacity(0.2).ignoresSafeArea(edges: bleed)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(closeLabel)
            // Exactly as faded as the surface is closed, mid-drag and mid-settle included.
            .opacity(1 - min(max(motion.closed, 0), 1))
            surface
                .background(alignment: edge == .leading ? .leading : .trailing) {
                    backing
                        .ignoresSafeArea(edges: bleed)
                        .frame(width: Self.overpull)
                        .offset(x: direction * Self.overpull)
                        .accessibilityHidden(true)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
                    width = $0
                    motion.width = $0
                }
                .modifier(Slide(closed: motion.closed, travel: width > 0 ? width : 2000, direction: direction, drive: motion))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .leading ? .leading : .trailing)
        .modifier(DrawerPan(drive: motion, direction: direction))
        // Closed and at rest it is not there to touch; still moving, it can be caught.
        .allowsHitTesting(isOpen || motion.moving)
        .accessibilityHidden(!isOpen)
        .onAppear {
            motion.commit = { isOpen = $0 }
            motion.rest(open: isOpen)
        }
        .onChange(of: isOpen) { _, open in motion.follow(open: open) }
        .onChange(of: reduceMotion, initial: true) { motion.reduceMotion = reduceMotion }
    }

}

/// Moves the surface off its side by how closed it is, and notes where it is drawn on every
/// frame, so a finger that catches it mid-settle takes it from there and not from where it was going.
private struct Slide: ViewModifier, Animatable {
    var closed: CGFloat
    let travel: CGFloat
    let direction: CGFloat
    let drive: DrawerDrive

    var animatableData: CGFloat {
        get { closed }
        set { closed = newValue }
    }

    func body(content: Content) -> some View {
        drive.shown = closed
        return content.offset(x: direction * closed * travel)
    }
}

/// Lets a sideways drag move a drawer. Up-and-down drags are left to whatever scrolls underneath,
/// and a drag that starts on a button moves the drawer instead of pressing the button, as scrolling does.
struct DrawerPan: ViewModifier {
    let drive: DrawerDrive
    /// The sign of a sideways movement that closes the drawer.
    let direction: CGFloat
    /// Only a drag towards open starts it: for a view the drawer is pulled out of.
    var opensOnly = false
    var enabled = true

    func body(content: Content) -> some View {
        #if canImport(UIKit)
        // The recogniser that can tell a sideways drag from a scroll came with iOS 18. Before it,
        // the drawer opens and closes with its buttons.
        if #available(iOS 18.0, *) {
            content.gesture(SidewaysPan(drive: drive, direction: direction, opensOnly: opensOnly, enabled: enabled))
        } else {
            content
        }
        #else
        // On Mac there is no finger on the surface: it opens and closes with its buttons, and a
        // click on the dimmed page.
        content
        #endif
    }
}

#if canImport(UIKit)
@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let drive: DrawerDrive
    let direction: CGFloat
    let opensOnly: Bool
    let enabled: Bool

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var direction: CGFloat = -1
        var opensOnly = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            return !opensOnly || velocity.x * direction < 0
        }

        /// Beside a list's own scrolling only, so a sideways drag that starts on the list still
        /// moves the drawer. Everything else (a button under the finger) gives way to the drag.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = enabled
        context.coordinator.direction = direction
        context.coordinator.opensOnly = opensOnly
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.direction = direction
        context.coordinator.opensOnly = opensOnly
        pan.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began:
            // Counted from here, not from where the finger first touched: the few points it moved
            // before the drag was recognised would otherwise show as a jump.
            pan.setTranslation(.zero, in: pan.view)
            drive.grab()
        case .changed:
            drive.drag(by: pan.translation(in: pan.view).x * direction)
        case .ended:
            drive.release(velocity: pan.velocity(in: pan.view).x * direction)
        case .cancelled, .failed:
            drive.cancel()
        default:
            break
        }
    }
}
#endif
