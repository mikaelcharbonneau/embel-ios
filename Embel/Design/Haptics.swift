#if canImport(UIKit)
import UIKit
#endif

/// The app's haptics, in one place so every screen answers the same way. They mark the few moments
/// worth feeling: a choice made, something sent, Embel's answer arriving, a thing done or failed.
/// Plain navigation, scrolling and typing stay silent, so the taps keep their meaning. The system
/// plays nothing when the person turned System Haptics off, or on a device without a Taptic Engine.
/// A Mac plays none: its trackpad's taps belong to the system's own controls.
///
/// The Android app has the same list (`ui/components/Haptics.kt`); keep the two in step.
@MainActor
enum Haptics {
    enum Event {
        /// A choice ticked, unticked or switched: an option, a thumb, Copy.
        case selection
        /// Something sent on its way: a message, an answer.
        case send
        /// Embel's reply arrived while the conversation was open.
        case arrived
        /// Something finished and was saved: a style, a purchase, a restored project.
        case success
        /// Something could not be done; the screen says what.
        case failure
    }

    #if canImport(UIKit)
    private static let selection = UISelectionFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let notice = UINotificationFeedbackGenerator()
    #endif

    /// Plays the haptic for `event`. Call it in the same action that changes what is on screen, so
    /// the tap and the change land together.
    static func play(_ event: Event) {
        #if canImport(UIKit)
        switch event {
        case .selection: selection.selectionChanged()
        case .send: light.impactOccurred()
        case .arrived: soft.impactOccurred()
        case .success: notice.notificationOccurred(.success)
        case .failure: notice.notificationOccurred(.error)
        }
        #endif
    }

    /// Wakes the Taptic Engine a moment before a haptic that is about to play, such as when a
    /// finger lands on something it may drag, so the tap is not late.
    static func prepare(_ event: Event) {
        #if canImport(UIKit)
        switch event {
        case .selection: selection.prepare()
        case .send: light.prepare()
        case .arrived: soft.prepare()
        case .success, .failure: notice.prepare()
        }
        #endif
    }
}
