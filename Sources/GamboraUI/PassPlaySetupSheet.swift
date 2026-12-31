import GamboraAI
import GamboraCore
import GamboraReplay
import SwiftUI

public struct PassPlaySetupSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    @State private var whiteID: UUID
    @State private var blackID: UUID
    @State private var oddsKind: OddsKind = .equal
    @State private var oddsGiver: Side = .black
    @State private var clockStyle: ClockStyle = .none
    @State private var whiteMinutes: Int = 15
    @State private var blackMinutes: Int = 5
    @State private var coachChoice: CoachChoice = .learnerOnly
    @State private var autoRotate: Bool

    enum ClockStyle: String, CaseIterable { case none, equal, unequal }
    enum CoachChoice: String, CaseIterable { case off, learnerOnly, both }

    public init(model: AppModel) {
        self.model = model
        let all = model.profiles.db.profiles
        let first = all.first?.id ?? UUID()
        let second = (all.count > 1 ? all[1].id : first)
        _whiteID = State(initialValue: first)
        _blackID = State(initialValue: second)
        _autoRotate = State(initialValue: model.settings.values.passPlayAutoRotate)
    }

    public var body: some View {
        Themed(mode: model.settings.values.theme, accent: model.settings.values.accent) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Eyebrow("Pass & Play · One Mac")
                        Text("Play together on this Mac").font(.system(size: 20, weight: .bold))
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(.app)
                }

                // Player profiles
                HStack(spacing: 10) {
                    profilePicker(title: "White", selection: $whiteID)
                    Button {
                        let tmp = whiteID
                        whiteID = blackID
                        blackID = tmp
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                    }
                    .buttonStyle(.app)
                    .help("Swap White and Black")
                    profilePicker(title: "Black", selection: $blackID)
                }

                if let suggestion = HandicapAdvisor.suggest(recentGames: model.replay.games, whiteProfileID: whiteID, blackProfileID: blackID) {
                    HStack(spacing: 10) {
                        Image(systemName: "scale.3d").foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Suggested balance: \(suggestion.summary)").font(.system(size: 12.5, weight: .semibold))
                            Text(suggestion.reason).font(.system(size: 11)).foregroundStyle(palette.muted)
                        }
                        Spacer()
                        Button("Apply") {
                            oddsKind = suggestion.recommendedOdds.kind
                            oddsGiver = suggestion.recommendedOdds.giver
                        }.buttonStyle(.app(.primary))
                    }
                    .padding(10)
                    .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.accent))
                }

                // Odds
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Make the game even").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        if oddsKind != .equal {
                            Choices(values: [(Side.black, "Black gives odds"), (Side.white, "White gives odds")], selection: $oddsGiver, label: "Side giving odds")
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(OddsKind.allCases) { kind in
                            let chosen = oddsKind == kind
                            Button { oddsKind = kind } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(kind.title).font(.system(size: 12.5, weight: .semibold))
                                    Text(kind.summary(giver: oddsGiver)).font(.system(size: 10.5)).foregroundStyle(palette.muted).lineLimit(2)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(chosen ? palette.accentSoft : palette.inset, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(chosen ? palette.accent : palette.border))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Clock & Coach
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Clock").font(.system(size: 13, weight: .semibold))
                        Choices(values: [(ClockStyle.none, "No clock"), (.equal, "Equal"), (.unequal, "Extra time")], selection: $clockStyle, label: "Clock style")
                        if clockStyle == .equal {
                            Choices(values: [(5, "5m"), (10, "10m"), (15, "15m")], selection: $whiteMinutes, label: "Equal minutes")
                        } else if clockStyle == .unequal {
                            HStack(spacing: 8) {
                                Text("W: \(whiteMinutes)m").font(.system(size: 12, weight: .semibold, design: .monospaced))
                                Stepper("", value: $whiteMinutes, in: 1...60).labelsHidden()
                                Text("B: \(blackMinutes)m").font(.system(size: 12, weight: .semibold, design: .monospaced))
                                Stepper("", value: $blackMinutes, in: 1...60).labelsHidden()
                            }
                        } else {
                            Text("Untimed by default — take as long as you need.").font(.system(size: 11)).foregroundStyle(palette.muted)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.inset, in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Coach assistance").font(.system(size: 13, weight: .semibold))
                        Choices(values: [(CoachChoice.off, "Off"), (.learnerOnly, "Learner"), (.both, "Both")], selection: $coachChoice, label: "Coach assistance")
                        Text("Guided blunder warnings appear only for coached turns.").font(.system(size: 11)).foregroundStyle(palette.muted)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.inset, in: RoundedRectangle(cornerRadius: 10))
                }

                Toggle(isOn: $autoRotate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Turn the board automatically after each move").font(.system(size: 13, weight: .medium))
                        Text("Smooth 180° OrbitCamera rotation (~0.6 s) on the same Metal view; instant with Reduce Motion.").font(.system(size: 11)).foregroundStyle(palette.muted)
                    }
                }
                .toggleStyle(SwitchStyle())

                HStack {
                    Text("Profiles and progress stay local on this Mac.").font(.system(size: 11.5)).foregroundStyle(palette.muted)
                    Spacer()
                    Button("Start Pass & Play") {
                        let clocks: (white: Double, black: Double)?
                        switch clockStyle {
                        case .none: clocks = nil
                        case .equal: clocks = (Double(whiteMinutes * 60), Double(whiteMinutes * 60))
                        case .unequal: clocks = (Double(whiteMinutes * 60), Double(blackMinutes * 60))
                        }
                        let coachSide: Side?
                        let mode: CoachMode
                        switch coachChoice {
                        case .off:
                            mode = .off; coachSide = nil
                        case .learnerOnly:
                            mode = .guided
                            let whiteProfile = model.profiles.db.profiles.first { $0.id == whiteID }
                            coachSide = (whiteProfile?.isLearner == true) ? .white : .black
                        case .both:
                            mode = .guided; coachSide = nil
                        }
                        model.startPassAndPlay(
                            whiteProfileID: whiteID,
                            blackProfileID: blackID,
                            odds: OddsConfig(kind: oddsKind, giver: oddsGiver),
                            clocks: clocks,
                            coachMode: mode,
                            coachOnlySide: coachSide,
                            autoRotate: autoRotate
                        )
                        dismiss()
                    }
                    .buttonStyle(.app(.primary))
                }
            }
            .padding(22)
            .frame(width: 660)
        }
    }

    private func profilePicker(title: String, selection: Binding<UUID>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.muted)
            Picker(title, selection: selection) {
                ForEach(model.profiles.db.profiles) { p in
                    Text("\(p.avatar) \(p.nickname)\(p.isLearner ? " (Learner)" : "")").tag(p.id)
                }
            }
            .labelsHidden()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.border))
    }
}
