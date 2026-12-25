import GamboraAudio
import SwiftUI

/// The Audio page of Settings.
struct AudioSettings: View {
    let sound: SoundPlayer
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    private var audio: SoundSettings { settings.values.audio }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Toggle("Sound effects", isOn: $settings.values.audio.isOn).toggleStyle(SwitchStyle())
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 12) {
                    Text("Master volume").font(.system(size: 13))
                    Spacer()
                    Track(value: $settings.values.audio.volume, range: 0...1, label: "Master volume").frame(width: 230)
                    percent(audio.volume)
                }
                HStack(spacing: 10) { ForEach(SoundProfile.allCases) { card($0) } }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Sound profile")
                Toggle("Spatial stereo, left to right across the board", isOn: $settings.values.audio.isSpatial).toggleStyle(SwitchStyle())
                VStack(spacing: 0) {
                    ForEach(SoundCategory.allCases) { category in
                        if category != .board { Divider().overlay(palette.border) }
                        row(category)
                    }
                }
                .padding(.horizontal, 12)
                .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
            }
            .disabled(!audio.isOn)
            .opacity(audio.isOn ? 1 : 0.45)
            HStack(spacing: 10) {
                Text("⇧⌘M mutes everything.").font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer()
                Button("Preview Sound") { sound.preview() }.buttonStyle(.app).disabled(!audio.isOn)
                    .accessibilityHint("Plays a move, a capture and a check in \(audio.profile.title)")
                Button("Reset Audio Defaults") { settings.resetAudio() }.buttonStyle(.app).disabled(audio == SoundSettings())
            }
        }
    }

    private func percent(_ value: Double) -> some View {
        Text("\(Int((value * 100).rounded()))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.secondary).frame(width: 38, alignment: .trailing)
    }

    private func card(_ profile: SoundProfile) -> some View {
        let chosen = audio.profile == profile
        return Button { settings.values.audio.profile = profile } label: {
            VStack(alignment: .leading, spacing: 6) {
                Waveform(profile: profile).frame(height: 30)
                Text(profile.title).font(.system(size: 13, weight: .semibold))
                Text(profile.detail).font(.system(size: 11)).foregroundStyle(palette.secondary).lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chosen ? palette.accentSoft : palette.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? palette.accent : palette.border, lineWidth: chosen ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(profile.title). \(profile.detail)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// One group: its switch, its volume, and a button that plays it as it sounds in a game.
    private func row(_ category: SoundCategory) -> some View {
        let channel = audio[category]
        return HStack(spacing: 10) {
            Toggle("", isOn: $settings.values.audio[category].isOn).toggleStyle(SwitchStyle(gap: 0)).fixedSize().scaleEffect(0.82)
                .accessibilityLabel(category.title)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.title).font(.system(size: 13, weight: .medium))
                Text(category.detail).font(.system(size: 11)).foregroundStyle(palette.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Group {
                Track(value: $settings.values.audio[category].volume, range: 0...1, label: "\(category.title) volume").frame(width: 112)
                percent(channel.volume)
                Button { sound.preview(category) } label: {
                    Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(palette.accent).frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Preview \(category.title)")
                .accessibilityLabel("Preview \(category.title)")
            }
            .disabled(!channel.isOn)
            .opacity(channel.isOn ? 1 : 0.4)
        }
        .frame(height: 41)
    }
}

/// The first moments of a capture, drawn from the samples that are played.
private struct Waveform: View {
    let profile: SoundProfile
    @Environment(\.palette) private var palette

    private static let shapes: [SoundProfile: [CGFloat]] = Dictionary(uniqueKeysWithValues: SoundProfile.allCases.map { profile in
        let samples = SoundSynth.samples(.capture, profile), bars = 40, part = Int(0.21 * SoundSynth.sampleRate) / bars
        return (profile, (0..<bars).map { bar in CGFloat(samples[(bar * part)..<((bar + 1) * part)].map { abs($0) }.max() ?? 0) })
    })

    var body: some View {
        Canvas { context, size in
            let bars = Waveform.shapes[profile] ?? [], step = size.width / CGFloat(max(1, bars.count))
            for (index, level) in bars.enumerated() {
                let height = max(2, level * size.height * 1.1)
                let bar = CGRect(x: CGFloat(index) * step + step * 0.2, y: (size.height - height) / 2, width: step * 0.6, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: step * 0.3), with: .color(palette.accent))
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}
