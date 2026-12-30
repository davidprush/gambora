import GamboraNet
import SwiftUI

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content
    @Environment(\.palette) private var palette

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border))
    }
}

/// Small spaced heading above a group.
struct Eyebrow: View {
    let text: String
    @Environment(\.palette) private var palette
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.1).foregroundStyle(palette.muted).lineLimit(1)
    }
}

struct Pill: View {
    let text: String
    var color: Color?
    var filled = false
    @Environment(\.palette) private var palette

    var body: some View {
        let tone = color ?? palette.accent
        let filledForeground = color == nil ? palette.onAccent : Color.white
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(filled ? filledForeground : tone)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(filled ? tone : tone.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tone.opacity(filled ? 0 : 0.55)))
    }
}

/// The rules of a match on one line, with a lock. They can only be read.
struct RulesBadge: View {
    let rules: MatchRules
    /// False when the other Mac runs an older version that cannot lock anything.
    var isKept = true
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isKept ? "lock.fill" : "lock.trianglebadge.exclamationmark.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.gold)
            Text(rules.summary + (isKept ? "" : " · This Mac only")).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(palette.text)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 25)
        .background(palette.card.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(palette.gold.opacity(0.6)))
        .accessibilityElement()
        .accessibilityLabel("Locked match rules: \(rules.tags.joined(separator: ", "))")
    }
}

/// The same rules as separate tags, for the LAN page.
struct RulesTags: View {
    let rules: MatchRules
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.gold)
            tag(rules.timeControl.title, true)
            tag(rules.tags[1], rules.hints)
            tag(rules.tags[2], rules.liveEval)
            tag(rules.tags[3], rules.allowTakebacks)
        }
        .accessibilityElement()
        .accessibilityLabel("Locked match rules: \(rules.tags.joined(separator: ", "))")
    }

    private func tag(_ text: String, _ isOn: Bool) -> some View { Pill(text: text, color: isOn ? palette.cyan : palette.secondary) }
}

/// Text that floats over the 3D board.
struct Floating<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.palette) private var palette
    var body: some View {
        content
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.card.opacity(0.90), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border))
    }
}

struct AppButton: ButtonStyle {
    enum Kind { case primary, plain, danger }
    var kind = Kind.plain
    var wide = false
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(kind == .primary ? palette.onAccent : kind == .danger ? palette.red : palette.text)
            .padding(.horizontal, wide ? 6 : 14)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 34)
            .background(kind == .primary ? palette.accent : palette.raised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(kind == .primary ? Color.clear : palette.border))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 9))
    }
}

extension ButtonStyle where Self == AppButton {
    static var app: AppButton { AppButton() }
    static func app(_ kind: AppButton.Kind, wide: Bool = false) -> AppButton { AppButton(kind: kind, wide: wide) }
}

/// One choice from a short list, shown as capsules.
struct Choices<Value: Hashable>: View {
    let values: [(Value, String)]
    @Binding var selection: Value
    var label: String
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            ForEach(values, id: \.0) { value, title in
                let chosen = value == selection
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(chosen ? palette.onAccent : palette.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(chosen ? palette.accent : palette.raised, in: Capsule())
                        .overlay(Capsule().strokeBorder(chosen ? Color.clear : palette.border))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Horizontal track with a round thumb.
struct Track: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    var label: String
    var onEnd: () -> Void = {}
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 16)
            let share = (value - range.lowerBound) / max(range.upperBound - range.lowerBound, 1e-9)
            ZStack(alignment: .leading) {
                Capsule().fill(palette.isDark ? palette.raised : palette.border).frame(height: 5)
                Capsule().fill(palette.accent).frame(width: 8 + width * share, height: 5)
                Circle().fill(.white).frame(width: 16, height: 16).overlay(Circle().strokeBorder(Color.black.opacity(0.18)))
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1).offset(x: width * share)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { set((($0.location.x - 8) / width)) }.onEnded { _ in onEnd() })
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value.formatted(.number.precision(.fractionLength(0...1))))
        .accessibilityAdjustableAction { direction in
            let jump = step > 0 ? step : (range.upperBound - range.lowerBound) / 20
            value = min(max(value + (direction == .increment ? jump : -jump), range.lowerBound), range.upperBound)
            onEnd()
        }
    }

    private func set(_ share: Double) {
        var next = range.lowerBound + min(max(share, 0), 1) * (range.upperBound - range.lowerBound)
        if step > 0 { next = (next / step).rounded() * step }
        value = min(max(next, range.lowerBound), range.upperBound)
    }
}

struct SwitchStyle: ToggleStyle {
    var gap: CGFloat = 12
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: gap > 0 ? nil : 0) {
                configuration.label.font(.system(size: 13))
                if gap > 0 { Spacer(minLength: gap) }
                Capsule()
                    .fill(configuration.isOn ? palette.accent : palette.muted.opacity(0.45))
                    .frame(width: 36, height: 21)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).padding(2.5).shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct Field: View {
    let prompt: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var onFocus: (Bool) -> Void = { _ in }
    @FocusState private var focused: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .medium, design: .monospaced))
            .focused($focused)
            .onSubmit(onSubmit)
            .onChange(of: focused) { onFocus(focused) }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(palette.inset, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(focused ? palette.accent : palette.border))
    }
}
