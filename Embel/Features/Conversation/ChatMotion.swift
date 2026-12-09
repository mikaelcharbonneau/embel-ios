import SwiftUI
import UIKit

// How the brand conversation moves, as on the web (docs/chat-feedback.md in the web app): a
// shimmer on status text, a thinking panel with Embel's thoughts, replies that appear word by
// word when they arrive, and Copy, Try again and thumbs up or down under each reply. With Reduce
// Motion on, nothing moves: the same text simply appears.

/// Status text with a light sweeping across it while Embel works ("Thinking", "Sending…").
struct ShimmerText: View {
    let text: String
    var font: Font = .embelSmall
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let label = Text(text).font(font)
        if reduceMotion {
            label.foregroundStyle(Tokens.Palette.textMuted)
        } else {
            TimelineView(.animation) { context in
                // One sweep every 2 seconds, left to right, as the web's `.e-shimmer`.
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
                label
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .overlay {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: Tokens.Palette.text, location: 0.5),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: UnitPoint(x: phase * 3 - 1.5, y: 0.5),
                            endPoint: UnitPoint(x: phase * 3 - 0.5, y: 0.5)
                        )
                        .mask(label)
                    }
            }
        }
    }
}

/// Embel's thoughts on one turn. Live while it works: a shimmering "Thinking", a timer from 2
/// seconds on, and the thoughts as they arrive. Afterwards a closed panel, "Thought for N seconds",
/// that opens to show them; nothing at all when Embel left no thoughts.
struct ThinkingPanel: View {
    let live: Bool
    var label: String = "Thinking"
    var startedAt: Date?
    var seconds: Int?
    let parts: [ThoughtPart]
    @State private var open = false

    var body: some View {
        if live {
            VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                HStack(spacing: Tokens.Space.s2) {
                    ShimmerText(text: label)
                    if let startedAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let elapsed = Int(context.date.timeIntervalSince(startedAt))
                            if elapsed >= 2 {
                                Text("\(elapsed)s")
                                    .font(.embelCaption.monospacedDigit())
                                    .foregroundStyle(Tokens.Palette.textMuted)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Embel is thinking")
                if !parts.isEmpty {
                    thoughts
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .animation(Tokens.Motion.enter, value: parts)
        } else if !parts.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { open.toggle() }
                } label: {
                    HStack(spacing: Tokens.Space.s1) {
                        Text(Self.durationLabel(seconds))
                            .font(.embelSmall)
                        Image(systemName: "chevron.right")
                            .font(.embelCaption.weight(.semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? "Hides Embel’s thoughts" : "Shows Embel’s thoughts")
                if open { thoughts.transition(.opacity) }
            }
        }
    }

    private var thoughts: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    if let title = part.title {
                        Text(title)
                            .font(.embelSmall.weight(.medium))
                            .foregroundStyle(Tokens.Palette.text)
                    }
                    if !part.text.isEmpty {
                        Text(part.text)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }
            }
        }
        .padding(.leading, Tokens.Space.s3)
        .overlay(alignment: .leading) {
            Rectangle().fill(Tokens.Palette.border).frame(width: Tokens.Size.border)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Thought for 12 seconds", "Thought for 2 minutes", as on the web.
    static func durationLabel(_ seconds: Int?) -> String {
        guard let seconds else { return "Thought" }
        if seconds < 60 { return "Thought for \(seconds) second\(seconds == 1 ? "" : "s")" }
        let minutes = Int((Double(seconds) / 60).rounded())
        return "Thought for \(minutes) minute\(minutes == 1 ? "" : "s")"
    }
}

/// A reply's text. When `animate`, its words fade in one after another (at most 1.6 seconds in
/// all), once; otherwise, and with Reduce Motion, it is all there at once.
struct RevealText: View {
    let text: String
    let animate: Bool
    var font: Font = .embelBody
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    var body: some View {
        if !animate || reduceMotion {
            plain
        } else {
            let words = text.split(separator: " ", omittingEmptySubsequences: false)
            let step = min(0.032, 1.6 / Double(max(words.count, 1)))
            TimelineView(.animation(paused: done(words.count, step))) { context in
                let elapsed = start.map { context.date.timeIntervalSince($0) } ?? 0
                words.enumerated().reduce(Text("")) { line, word in
                    let shown = elapsed >= Double(word.offset) * step
                    let piece = Text(verbatim: (word.offset == 0 ? "" : " ") + word.element)
                        .foregroundStyle(shown ? Tokens.Palette.text : Color.clear)
                    return line + piece
                }
                .font(font)
            }
            .onAppear { if start == nil { start = .now } }
            .accessibilityLabel(text)
        }
    }

    private var plain: some View {
        Text(text).font(font).foregroundStyle(Tokens.Palette.text)
    }

    private func done(_ count: Int, _ step: Double) -> Bool {
        guard let start else { return false }
        return Date.now.timeIntervalSince(start) > Double(count) * step + 0.1
    }
}

/// The options of a question that arrived while the conversation was open follow Embel's reply in:
/// they fade and rise 8 points over 300 ms, 80 ms behind it, as on the web (its docs/motion.md,
/// "Results arriving"). Options that were already there when the conversation was opened are
/// simply there. With Reduce Motion they fade in with the reply, with no delay and no movement.
struct ArrivesAfterReply: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool

    init(arrived: Bool) {
        _shown = State(initialValue: !arrived)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                guard !shown else { return }
                let motion = reduceMotion ? Tokens.Motion.fade : Tokens.Motion.arrive.delay(Tokens.Motion.afterReply)
                withAnimation(motion) { shown = true }
            }
    }
}

extension View {
    /// See `ArrivesAfterReply`.
    func arrivesAfterReply(_ arrived: Bool) -> some View { modifier(ArrivesAfterReply(arrived: arrived)) }
}

/// Copy, Try again and thumbs up or down, under one of Embel's replies.
struct ReplyActions: View {
    let text: String
    let rating: String?
    let onRate: (String) -> Void
    /// Nil when Try again is not offered here.
    let onRetry: (() -> Void)?
    var retryDisabled = false
    @State private var copied = false

    var body: some View {
        HStack(spacing: 0) {
            action(copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy") {
                UIPasteboard.general.string = text
                Haptics.play(.selection)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
            if let onRetry {
                action("arrow.counterclockwise", label: "Try again", action: onRetry)
                    .disabled(retryDisabled)
            }
            thumb("up", label: "Good reply")
            thumb("down", label: "Bad reply")
        }
        .foregroundStyle(Tokens.Palette.textMuted)
        .padding(.leading, -Tokens.Space.s2)
    }

    private func thumb(_ value: String, label: String) -> some View {
        let pressed = rating == value
        return action("hand.thumbs\(value)\(pressed ? ".fill" : "")", label: label) {
            Haptics.play(.selection)
            onRate(value)
        }
            .foregroundStyle(pressed ? Tokens.Palette.text : Tokens.Palette.textMuted)
            .accessibilityAddTraits(pressed ? .isSelected : [])
    }

    private func action(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.embelSmall)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// "Jump to latest", over the bottom of the conversation when the person has scrolled up.
struct JumpToLatest: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Jump to latest", systemImage: "arrow.down")
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
                .padding(.horizontal, Tokens.Space.s3)
                .frame(height: 32)
                .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                        .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                )
        }
        .buttonStyle(.plain)
        .padding(.bottom, Tokens.Space.s3)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

/// Tells whether the scroll view shows its end (iOS 18 and later; before, it always does).
struct FollowsEnd: ViewModifier {
    @Binding var atEnd: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 48
            } action: { _, isAtEnd in
                atEnd = isAtEnd
            }
        } else {
            content
        }
    }
}
