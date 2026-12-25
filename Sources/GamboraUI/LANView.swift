import AppKit
import GamboraCore
import GamboraNet
import SwiftUI

struct LANView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var side = Side.white
    @State private var minutes = 10
    @State private var share: NSView?
    @Environment(\.palette) private var palette

    private var lan: LANSession { model.lan }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Two Macs, one local network").font(.system(size: 20, weight: .bold))
                Spacer()
                Text("No accounts · no internet required").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
            .padding(.horizontal, 4)
            HStack(spacing: 14) {
                VStack(spacing: 14) {
                    hostCard
                    inviteCard.frame(height: 236)
                }
                VStack(spacing: 14) {
                    nearbyCard
                    joinCard.frame(height: 190)
                    connectionCard.frame(height: 150)
                }
            }
        }
        .padding(14)
        .onAppear { if !lan.isBrowsing { lan.startBrowsing() } }
    }

    // MARK: Host

    private var hostCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Eyebrow("Host a match")
                    Spacer()
                    Pill(text: "TLS-PSK encrypted", color: palette.green)
                }
                if let code = lan.code, lan.engine?.role == .host {
                    VStack(spacing: 8) {
                        Text("Share this code").font(.system(size: 13)).foregroundStyle(palette.secondary)
                        Text(code.description).font(.system(size: 52, weight: .bold, design: .monospaced)).foregroundStyle(palette.gold).textSelection(.enabled)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity)
                    Text(code.link.absoluteString).font(.system(size: 15, weight: .medium, design: .monospaced)).textSelection(.enabled)
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .background(palette.inset, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.border))
                    HStack(spacing: 10) {
                        Button("Copy Link") { copy(code.link.absoluteString, "Link copied.") }.buttonStyle(.app)
                        Button("Copy Code") { copy(code.description, "Code copied.") }.buttonStyle(.app)
                        Button("Share via iMessage") { Invite.message(code, from: share) }.buttonStyle(.app(.primary, wide: true))
                    }
                    Text("The code expires when the match ends. Only Macs on this network can join.").font(.system(size: 12)).foregroundStyle(palette.muted)
                    Spacer(minLength: 0)
                    HStack {
                        Text("You play \(lan.engine?.localSide.name ?? "White") · \(lan.engine?.minutes.map { "\($0) min each" } ?? "no clock")").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button("Stop Hosting") { model.leaveMatch() }.buttonStyle(.app(.danger))
                    }
                } else {
                    Text("Open a match on this Mac, then send the code to the other player.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                    setting("You play") { Choices(values: [(Side.white, "White"), (.black, "Black")], selection: $side, label: "Your colour") }
                    setting("Clock") { Choices(values: [(0, "None"), (5, "5 min"), (10, "10 min"), (30, "30 min")], selection: $minutes, label: "Clock") }
                    setting("Your name") {
                        Field(prompt: "Player", text: $settings.values.playerName, onFocus: { model.isTyping = $0 }).frame(width: 210)
                    }
                    Text("Nearby players see this name.").font(.system(size: 12)).foregroundStyle(palette.muted)
                    Spacer(minLength: 0)
                    Button("Host Match") { model.hostMatch(side: side, minutes: minutes) }.buttonStyle(.app(.primary, wide: true)).disabled(lan.state == .connected)
                }
            }
        }
    }

    private func setting<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer()
            control()
        }
    }

    private var inviteCard: some View {
        let code = lan.engine?.role == .host ? lan.code : nil
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Invite")
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Join my Gambora match").font(.system(size: 13, weight: .bold))
                        Text(code?.link.absoluteString ?? "gambora://join/GMB-····").font(.system(size: 12, design: .monospaced))
                        Text("Code \(code?.description ?? "GMB-····")").font(.system(size: 12))
                    }
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(14)
                    .background(Color(hex: 0x1668DC), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .opacity(code == nil ? 0.6 : 1)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The link opens Gambora on the other Mac and fills in the code.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Works with Messages, Mail, Notes and any app that accepts a link.").font(.system(size: 12)).foregroundStyle(palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Button { if let code { Invite.sheet(code, from: share) } } label: { Label("Open Share Sheet", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.app(.plain, wide: true)).disabled(code == nil).background(ViewAnchor(view: $share))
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
                    if lan.isBrowsing { Pill(text: "Scanning local network", color: palette.accent) }
                }
                if lan.nearby.isEmpty {
                    Text("No open matches found yet. Matches appear here as soon as another Mac on this network hosts one.")
                        .font(.system(size: 13)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(lan.nearby) { match in
                                HStack(spacing: 12) {
                                    Text("G").font(.system(size: 16, weight: .bold)).foregroundStyle(palette.gold).frame(width: 34, height: 34)
                                        .background(palette.raised, in: RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Gambora match · \(match.name)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        Text(match.guestSide.map { "You would play \($0.name)" } ?? "Waiting for opponent").font(.system(size: 12)).foregroundStyle(palette.secondary)
                                    }
                                    Spacer()
                                    Button("Join") { model.joinMatch(match) }.buttonStyle(.app(.primary)).disabled(isBusy)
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

    private var isBusy: Bool { lan.state == .joining || lan.state == .connected || lan.state == .reconnecting || lan.engine?.role == .host }

    private var joinCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Paste link or enter code")
                HStack(spacing: 10) {
                    Field(prompt: "GMB-4829", text: $model.joinText, onSubmit: { if !isBusy { model.joinMatch() } }, onFocus: { model.isTyping = $0 })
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
        case .hosting: ("Waiting for the other player", palette.gold)
        case .joining: ("Joining", palette.gold)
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
                        Button("Leave") { model.leaveMatch() }.buttonStyle(.app(.danger))
                    }
                }
                Text(detail).font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
        }
    }

    private var detail: String {
        switch lan.state {
        case .connected: return (lan.latency.map { String(format: "%.1f ms · ", $0) } ?? "") + "Encrypted · Undo needs both players"
        case .reconnecting: return "Moves are kept and sent when the connection is back."
        default: return "Moves are checked on both Macs, and a dropped connection resumes by itself."
        }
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
