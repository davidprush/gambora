import AppKit
import GamboraCore
import GamboraNet
import SwiftUI

struct LANView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var share: NSView?
    private var showsTailscale: Bool { model.lanShowsTailscale }
    @Environment(\.palette) private var palette

    private var lan: LANSession { model.lan }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(showsTailscale ? "Play Over Tailscale" : "Two Macs, one local network").font(.system(size: 20, weight: .bold))
                Spacer()
                Choices(values: [(false, "Local LAN"), (true, "Tailscale")], selection: $model.lanShowsTailscale, label: "Network mode").frame(width: 210)
                Text("No accounts · encrypted TLS-PSK").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
            .padding(.horizontal, 4)
            if let problem = lan.problem, !showsTailscale { problemCard(problem) }
            if let req = lan.pendingPeerRequest, !showsTailscale {
                PeerApprovalCard(request: req, onApprove: { lan.approvePendingPeer(kind: $0) }, onDecline: { lan.declinePendingPeer() })
            }
            if showsTailscale {
                ScrollView { TailscaleConnectPanel(model: model, settings: settings) }
            } else {
            HStack(spacing: 14) {
                if isHosting {
                    hostCard
                    VStack(spacing: 14) {
                        stepsCard
                        if let code = lan.code { sentCard(code).frame(height: 168) }
                        connectionCard.frame(height: 160)
                    }
                    .frame(maxWidth: 430)
                } else {
                    VStack(spacing: 14) {
                        hostCard
                        inviteCard.frame(height: 150)
                    }
                    VStack(spacing: 14) {
                        nearbyCard
                        joinCard.frame(height: 160)
                        connectionCard.frame(height: 160)
                    }
                }
            }
            }
        }
        .padding(14)
        .onAppear { if !lan.isBrowsing, !isHosting { lan.startBrowsing() } }
        .onDisappear { if lan.state != .joining { lan.stopBrowsing() } }
        .onChange(of: isHosting) { if !isHosting, model.tab == .lan, !lan.isBrowsing { lan.startBrowsing() } }
    }

    private var isHosting: Bool { lan.engine?.role == .host }

    /// Says what stands between this Mac and the local network, and opens the switch for it.
    private func problemCard(_ problem: NetworkProblem) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(palette.gold)
            VStack(alignment: .leading, spacing: 3) {
                switch problem {
                case .denied, .unanswered:
                    Text("Gambora needs access to your local network").font(.system(size: 14, weight: .bold))
                    Text(problem == .denied ? "Access is off, so matches cannot be found or joined. Turn Gambora on in System Settings, under Privacy & Security, Local Network."
                        : "If macOS is asking, choose Allow. If it is not, turn Gambora on in System Settings, under Privacy & Security, Local Network.")
                        .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                case .other(let reason):
                    Text("The local network does not answer").font(.system(size: 14, weight: .bold))
                    Text("Check that Wi-Fi or Ethernet is connected. \(reason)").font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Button("Try Again") { lan.retryNetwork() }.buttonStyle(.app)
            if problem.needsAccess { Button("Open System Settings") { NSWorkspace.shared.open(AppModel.localNetworkSettings) }.buttonStyle(.app(.primary)) }
        }
        .padding(14)
        .background(palette.gold.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.gold.opacity(0.6)))
        .accessibilityElement(children: .contain)
    }

    // MARK: Host

    private var hostCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Eyebrow(isHosting ? "Your match is open" : "Host a match")
                    Spacer()
                    Pill(text: "TLS-PSK encrypted", color: palette.green)
                }
                if let code = lan.code, isHosting {
                    HStack(alignment: .center, spacing: 18) {
                        Text(code.description).font(.system(size: 60, weight: .bold, design: .monospaced)).foregroundStyle(palette.gold).textSelection(.enabled)
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 5) {
                            Text("Send this code or its link").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.secondary)
                            Text(code.link.absoluteString).font(.system(size: 13, weight: .medium, design: .monospaced)).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    if lan.codeChanges > 0 {
                        Label("Someone tried wrong codes, so this code is new. Send it again.", systemImage: "lock.rotation").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.red)
                    }
                    if let rules = lan.engine?.rules {
                        HStack(spacing: 12) {
                            RulesTags(rules: rules)
                            Spacer(minLength: 0)
                            Text("Locked for both players").font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1)
                        }
                    }
                    HostPreview(side: lan.engine?.localSide ?? .white, preferences: settings.values)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topLeading) {
                            Pill(text: "You play \(lan.engine?.localSide.name ?? "White")", color: palette.cyan)
                                .background(palette.card.opacity(0.85), in: Capsule()).padding(12)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
                    HStack(spacing: 10) {
                        Button("Copy Link") { copy(code.link.absoluteString, "Link copied.") }.buttonStyle(.app)
                        Button("Copy Code") { copy(code.description, "Code copied.") }.buttonStyle(.app)
                        Button { Invite.sheet(code, from: share) } label: { Label("Share…", systemImage: "square.and.arrow.up") }.buttonStyle(.app).background(ViewAnchor(view: $share))
                        Button("Share via iMessage") { Invite.message(code, from: share) }.buttonStyle(.app(.primary, wide: true))
                        Button(lan.state == .hosting ? "Stop Hosting" : "Leave Match") { model.requestLeave() }.buttonStyle(.app(.danger))
                    }
                } else {
                    setting("You play") { Choices(values: [(Side.white, "White"), (.black, "Black")], selection: $model.hostSide, label: "Your colour") }
                    setting("Your name", "Nearby players see it.") {
                        Field(prompt: "Player", text: $settings.values.playerName, onFocus: { model.isTyping = $0 }).frame(width: 210)
                    }
                    Divider().overlay(palette.border)
                    setting("Clock") {
                        Choices(values: TimeControl.presets.map { ($0, $0.minutes == nil ? "None" : $0.title) }, selection: $model.hostRules.timeControl, label: "Minutes and seconds per move")
                    }
                    HStack(alignment: .top, spacing: 12) {
                        rule("Hints", "On", $model.hostRules.hints)
                        rule("Live evaluation", "On", $model.hostRules.liveEval)
                        rule("Takebacks", "Ask first", $model.hostRules.allowTakebacks)
                    }
                    Label("These rules lock when the match opens and are the same for both players.", systemImage: "lock.fill")
                        .font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    // A small window has no room for a useful picture.
                    GeometryReader { geometry in
                        if geometry.size.height > 70 {
                            HostPreview(side: model.hostSide, preferences: settings.values)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
                        }
                    }
                    Button("Host Match") { model.hostMatch(side: model.hostSide, rules: model.hostRules) }.buttonStyle(.app(.primary, wide: true)).disabled(lan.state == .connected)
                }
            }
        }
    }

    private func setting<Control: View>(_ title: String, _ detail: String? = nil, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13, weight: .medium))
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(palette.muted) }
            Spacer(minLength: 0)
            control()
        }
        .lineLimit(1)
    }

    private func rule(_ title: String, _ on: String, _ value: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .medium))
            Choices(values: [(false, "Off"), (true, on)], selection: value, label: title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the other player does, in order.
    private var stepsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow("On the other Mac")
                Spacer(minLength: 10)
                stepRow(1, "Open Gambora on the same network", "Wi-Fi or Ethernet both work. No account is needed.")
                Spacer(minLength: 10)
                stepRow(2, "Open the link, or type the code", "The link fills in the code. The match also shows up there under Nearby games.")
                Spacer(minLength: 10)
                stepRow(3, "The game starts by itself", "Both boards open as soon as the other Mac proves it knows the code.")
                Spacer(minLength: 10)
                Text("The code works for this match only. It changes after \(LANSession.attemptLimit) wrong tries.").font(.system(size: 12)).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The message the other player gets.
    private func sentCard(_ code: MatchCode) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("The invite they get")
                HStack(spacing: 18) {
                    bubble(code.description)
                    Text("One click on the link opens Gambora there with the code filled in.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func bubble(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Join my Gambora match").font(.system(size: 13, weight: .bold))
            Text("gambora://join/\(code)").font(.system(size: 12, design: .monospaced))
            Text("Code \(code)").font(.system(size: 12))
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize()
        .padding(14)
        .background(Color(hex: 0x1668DC), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func stepRow(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(String(number)).font(.system(size: 15, weight: .bold)).foregroundStyle(palette.accent).frame(width: 32, height: 32).background(palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var inviteCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Invite")
                HStack(alignment: .top, spacing: 18) {
                    bubble("GMB-······").opacity(0.6)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Host a match to get a link. It opens Gambora on the other Mac and fills in the code.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Works with Messages, Mail, Notes and any app that accepts a link.").font(.system(size: 12)).foregroundStyle(palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func copy(_ text: String, _ done: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.notice = done
    }

    // MARK: Guest

    private var nearbyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Eyebrow("Nearby games")
                    Spacer()
                    if lan.isBrowsing, lan.problem == nil { Pill(text: "Scanning local network", color: palette.accent) }
                }
                if lan.nearby.isEmpty {
                    Text(lan.problem != nil ? "Matches cannot be found until the network answers." : "No open matches found yet. Matches appear here as soon as another Mac on this network hosts one.")
                        .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(lan.nearby) { match in
                                VStack(alignment: .leading, spacing: 9) {
                                    HStack(spacing: 12) {
                                        Text("G").font(.system(size: 16, weight: .bold)).foregroundStyle(palette.gold).frame(width: 34, height: 34)
                                            .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Gambora match · \(match.name)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                            Text(match.salt == nil ? "Runs a different Gambora version" : match.guestSide.map { "You would play \($0.name)" } ?? "Waiting for opponent").font(.system(size: 12)).foregroundStyle(palette.secondary)
                                        }
                                        Spacer()
                                        Button("Join") { model.joinMatch(match) }.buttonStyle(.app(.primary)).disabled(isBusy || match.salt == nil)
                                    }
                                    if let rules = match.rules { RulesTags(rules: rules) }
                                }
                                .padding(10)
                                .background(palette.inset, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Text("Found with Bonjour (_gambora._tcp). Codes are never broadcast.").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
        }
    }

    private var isBusy: Bool { lan.state == .joining || lan.state == .connected || lan.state == .reconnecting || isHosting }

    private var joinCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Paste link or enter code")
                HStack(spacing: 10) {
                    Field(prompt: "GMB-4829KX", text: $model.joinText, onSubmit: { if !isBusy { model.joinMatch() } }, onFocus: { model.isTyping = $0 })
                    Button(lan.state == .joining ? "Joining…" : "Join") { model.joinMatch() }.buttonStyle(.app(.primary)).disabled(isBusy || model.joinText.isEmpty)
                }
                Text(message.text).font(.system(size: 13, weight: message.isError ? .medium : .regular)).foregroundStyle(message.isError ? palette.red : palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    private var message: (text: String, isError: Bool) {
        if case .failed(let reason) = lan.state { return (reason, true) }
        if let notice = model.notice { return (notice, false) }
        return ("Paste the invite link or type the code from the host Mac.", false)
    }

    private var connectionCard: some View {
        let (title, color): (String, Color) = switch lan.state {
        case .connected: ("Connected to \(lan.engine?.opponentName ?? "the other Mac")", palette.green)
        case .reconnecting: ("Reconnecting to \(lan.engine?.opponentName ?? "the other Mac")", palette.gold)
        case .hosting: (lan.problem != nil ? "Waiting for the network" : lan.isAdvertised ? "Waiting for the other player" : "Opening the match", palette.gold)
        case .joining: (lan.problem != nil ? "Waiting for the network" : "Joining", palette.gold)
        case .idle, .failed: ("Not connected", palette.muted)
        }
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("Connection")
                HStack(spacing: 9) {
                    Circle().fill(color).frame(width: 11, height: 11)
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer()
                    if lan.state == .connected || lan.state == .reconnecting {
                        Button("Open Board") { model.tab = .play }.buttonStyle(.app(.primary))
                        Button("Leave") { model.requestLeave() }.buttonStyle(.app(.danger))
                    }
                }
                Text(detail).font(.system(size: 12)).foregroundStyle(palette.secondary)
                if let engine = lan.engine, engine.isReady { RulesBadge(rules: model.lockedRules ?? engine.rules, isKept: model.isKeptByPeer) }
            }
        }
    }

    private var detail: String {
        switch lan.state {
        case .connected: return (lan.latency.map { String(format: "%.1f ms · ", $0) } ?? "") + "Encrypted" + (lan.engine?.rules.allowTakebacks == true ? " · Undo needs both players" : "")
        case .reconnecting: return "Moves are kept and sent when the connection is back. Your choices are on the board."
        default: return "Moves are checked on both Macs, and a dropped connection resumes by itself."
        }
    }
}

/// The board the host will sit at.
private struct HostPreview: View {
    let side: Side
    let preferences: Preferences
    @StateObject private var board = BoardController()

    var body: some View {
        BoardView(controller: board, preferences: preferences)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                board.show(.start)
                board.face(side, animated: false)
            }
            .onChange(of: side) { board.face(side) }
    }
}

/// Gives AppKit panels a view to attach to.
struct ViewAnchor: NSViewRepresentable {
    @Binding var view: NSView?
    func makeNSView(context: Context) -> NSView {
        let anchor = NSView()
        DispatchQueue.main.async { view = anchor }
        return anchor
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
enum Invite {
    /// Opens a new Messages draft with the invite. Falls back to the Share Sheet when Messages is not set up.
    static func message(_ code: MatchCode, from view: NSView?) {
        let items = [DeepLink.inviteText(code)]
        if let service = NSSharingService(named: .composeMessage), service.canPerform(withItems: items) {
            service.perform(withItems: items)
        } else {
            sheet(code, from: view)
        }
    }

    static func sheet(_ code: MatchCode, from view: NSView?) {
        guard let view = view ?? NSApp.keyWindow?.contentView else { return }
        NSSharingServicePicker(items: [DeepLink.inviteText(code)]).show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }
}
