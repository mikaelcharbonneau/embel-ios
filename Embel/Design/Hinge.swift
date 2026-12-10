import SwiftUI

/// Whether this device has a hinge (iPhone Duo). A regular iPhone never reports one.
///
/// The app watches from its first screen, so a page that lays out differently on iPhone Duo knows
/// the answer before it is first shown.
@MainActor
enum DeviceHingeState {
    private(set) static var found = false

    fileprivate static func report(_ hinged: Bool) {
        if hinged { found = true }
    }
}

extension View {
    /// Calls `report` whenever the device says whether it has a hinge.
    func onHingeFound(_ report: @escaping @MainActor (Bool) -> Void = { _ in }) -> some View {
        modifier(HingeWatch(report: report))
    }
}

private struct HingeWatch: ViewModifier {
    let report: @MainActor (Bool) -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                let hinged = context.hinge != nil
                DeviceHingeState.report(hinged)
                report(hinged)
            }
        } else {
            content
        }
        #else
        // Only an iPhone can have a hinge.
        content
        #endif
    }
}
