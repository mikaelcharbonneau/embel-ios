import SwiftUI

/// Embel's design tokens, from `src/styles/embel/tokens.css` in the web app (the December 1, 2026
/// look: sharp corners, flat depth, a neutral ink accent). Keep the two in step; the names match the
/// CSS custom properties so a value is easy to find on either side.
enum Tokens {
    /// Colour. The app is light only, as the web app is (`color-scheme: light`).
    enum Palette {
        // Primitives
        static let neutral0 = Color(hex: 0xFFFFFF)
        static let neutral50 = Color(hex: 0xF7F7F5)
        static let neutral100 = Color(hex: 0xF1F0EE)
        static let neutral200 = Color(hex: 0xE4E3DF)
        static let neutral300 = Color(hex: 0xC9C8C2)
        static let neutral400 = Color(hex: 0x8A8985)
        static let neutral500 = Color(hex: 0x85847F)
        static let neutral600 = Color(hex: 0x696965)
        static let neutral700 = Color(hex: 0x52524E)
        static let neutral800 = Color(hex: 0x3A3A37)
        static let neutral900 = Color(hex: 0x191919)
        static let red50 = Color(hex: 0xFAEEEE)
        static let red100 = Color(hex: 0xF2DADA)
        static let red700 = Color(hex: 0xA42A2A)

        // Semantic
        static let bgCanvas = neutral50
        static let bgPaper = neutral0
        static let bgSunken = neutral100
        static let bgSelected = neutral100
        /// A pressed control: one step past the web app's hover (`--color-bg-pressed`).
        static let bgPressed = neutral200
        static let bgDangerSoft = red50
        static let bgDangerSoftPressed = red100
        static let bgSkeleton = neutral200
        static let text = neutral900
        static let textMuted = neutral600
        static let textDisabled = neutral500
        static let textDanger = red700
        static let border = neutral200
        static let borderStrong = neutral300
        static let borderControl = neutral400
        static let borderSelected = neutral900
        static let accent = neutral900
        static let accentHover = neutral800
        static let accentPressed = neutral700
        static let onAccent = neutral0
    }

    /// Motion, from the spec shared with the web and Android apps (`docs/motion.md` in the web app's
    /// repository). Only opacity and position move; entrances ease out and exits are a little
    /// quicker; a pressed control changes colour at once and does not shrink. SwiftUI animations
    /// start from the current value, so each of these can be interrupted. What a finger drags
    /// (the drawer, a sheet) follows the finger and settles with the system's spring instead.
    enum Motion {
        /// `--duration-fast`: colour changes, and every fade under Reduce Motion.
        static let fast: TimeInterval = 0.12
        /// `--menu-duration`: what closes.
        static let leave: TimeInterval = 0.15
        /// `--duration-base`: content entering.
        static let base: TimeInterval = 0.2
        /// `--duration-slow`: sheets, drawers and finished results.
        static let slow: TimeInterval = 0.3

        /// `--ease-out`, over `--duration-base`: content entering.
        static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: base)
        /// `--ease-out`, over `--duration-slow`: a result arriving while the person waits.
        static let arrive = Animation.timingCurve(0.23, 1, 0.32, 1, duration: slow)
        /// How far behind Embel's reply the options of its question start.
        static let afterReply: TimeInterval = 0.08
        /// `--ease-out`, over `--menu-duration`: content leaving.
        static let exit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: leave)
        /// `--ease-drawer`, over `--duration-slow`: a panel sliding in or out without a finger on it.
        static let drawer = Animation.timingCurve(0.32, 0.72, 0, 1, duration: slow)
        /// A plain fade over `--duration-fast`, for Reduce Motion.
        static let fade = Animation.easeOut(duration: fast)
    }

    /// Spacing, in points (`--space-*`).
    enum Space {
        static let s1: CGFloat = 4
        static let s2: CGFloat = 8
        static let s3: CGFloat = 12
        static let s4: CGFloat = 16
        static let s5: CGFloat = 20
        static let s6: CGFloat = 24
        static let s8: CGFloat = 32
        static let s10: CGFloat = 40
        static let s12: CGFloat = 48
    }

    /// Corner radius (`--radius-*`): 6 for controls, 8 for cards and panels, nothing pill-shaped.
    enum Radius {
        static let inset: CGFloat = 3
        static let control: CGFloat = 6
        static let card: CGFloat = 8
    }

    /// Component sizes.
    enum Size {
        /// `--button-height` and `--target-min`: nothing tappable is smaller.
        static let control: CGFloat = 44
        /// A sidebar row. A finger gets 44 points; a Mac's pointer keeps the web's 40.
        #if os(macOS)
        static let row: CGFloat = 40
        #else
        static let row: CGFloat = 44
        #endif
        /// `--field-max`: forms stay this narrow on wide screens, such as iPhone Duo's inner display.
        static let fieldMax: CGFloat = 480
        static let border: CGFloat = 1
        static let emptyVisual: CGFloat = 56
    }
}

/// Text roles (`--text-*`). Each maps to the nearest system text style, so text follows the
/// person's Dynamic Type setting. The web app's typefaces (Geist, and Instrument Sans for large
/// titles) are not bundled yet; the system font stands in.
///
/// A Mac's text styles are a size or two smaller than an iPhone's (its body text is 13 points), which
/// would make Embel's text smaller on a Mac than the website in a browser on the same Mac. A point on a
/// Mac is a CSS pixel at 100%, so the Mac uses the web app's own sizes.
extension Font {
    #if os(macOS)
    static let embelTitleLarge = Font.system(size: 24, weight: .medium)
    static let embelTitleMedium = Font.system(size: 20, weight: .medium)
    static let embelTitleSmall = Font.system(size: 16, weight: .medium)
    static let embelBody = Font.system(size: 16)
    static let embelLabel = Font.system(size: 14, weight: .medium)
    static let embelSmall = Font.system(size: 13)
    static let embelCaption = Font.system(size: 12)
    #else
    /// 24 / medium on the web.
    static let embelTitleLarge = Font.title2.weight(.medium)
    /// 20 / medium.
    static let embelTitleMedium = Font.title3.weight(.medium)
    /// 16 / medium.
    static let embelTitleSmall = Font.callout.weight(.medium)
    /// 16 / regular.
    static let embelBody = Font.callout
    /// 14 / medium.
    static let embelLabel = Font.subheadline.weight(.medium)
    /// 13 / regular.
    static let embelSmall = Font.footnote
    /// 12 / regular.
    static let embelCaption = Font.caption
    #endif
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
