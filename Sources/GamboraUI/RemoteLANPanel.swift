import AppKit
import GamboraCore
import GamboraNet
import SwiftUI

/// Play Over Tailscale connection, ordered fallback status, remote invite, and approved-peer management.
struct TailscaleConnectPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var addressInput = ""
    @State private var fallbackIPInput = ""
    @State private var codeInput = ""
    @State private var peerLabelInput = ""
    @State private var validationError: String?
    @State private var inviteHostAddress = ""
    @State private var copiedInvite = false
    @Environment(\.palette) private var palette

    private var lan: LANSession { model.lan }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let req = lan.pendingPeerRequest {
                PeerApprovalCard(request: req, onApprove: { kind in
                    lan.approvePendingPeer(kind: kind)
                }, onDecline: {
                    lan.declinePendingPeer()
                })
            }

            if case .unavailable(let reason) = lan.tailscaleAvailability {
                HStack(spacing: 10) {
                    Image(systemName: "network.slash").foregroundStyle(palette.gold)
                    Text(reason).font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.border))
            }

            if lan.engine?.role == .host {
                hostRemoteInviteCard
            } else {
                joinByAddressCard
            }

            if let planner = lan.routePlanner, !planner.entries.isEmpty {
                routeOrderCard(planner)
            }

            approvedPeersCard
        }
    }

    private var hostRemoteInviteCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Eyebrow("Remote invite (Tailscale)")
                    Spacer()
                    if let port = lan.port {
                        Text("Port \(port)").font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.muted)
                    }
                }
                Text("Enter your Mac's Tailscale name or 100.x address to copy a plain-text invite. Addresses are never placed in gambora:// links.")
                    .font(.system(size: 11.5)).foregroundStyle(palette.secondary)
                HStack(spacing: 8) {
                    TextField("peer-mac.tailnet.ts.net", text: $inviteHostAddress)
                        .textFieldStyle(.roundedBorder)
                    Button(copiedInvite ? "Copied" : "Copy invite") {
                        if let invite = lan.remoteInvite(hostAddress: inviteHostAddress) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(invite.text, forType: .string)
                            copiedInvite = true
                        }
                    }
                    .buttonStyle(.app(.primary))
                    .disabled(lan.remoteInvite(hostAddress: inviteHostAddress) == nil)
                }
            }
        }
    }

    private var joinByAddressCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow("Connect by address (Tailscale)")
                Text("Tries local Bonjour first, then your Tailscale MagicDNS name or 100.x address.")
                    .font(.system(size: 11.5)).foregroundStyle(palette.secondary)
                HStack(spacing: 8) {
                    TextField("peer-mac.tailnet.ts.net:port", text: $addressInput)
                        .textFieldStyle(.roundedBorder)
                    TextField("Code (GMB-XXXXXX)", text: $codeInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    Button("Connect") { connectDirect() }
                        .buttonStyle(.app(.primary))
                        .disabled(addressInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                TextField("Fallback 100.x IP (optional)", text: $fallbackIPInput)
                    .textFieldStyle(.roundedBorder)
                if let err = validationError {
                    Text(err).font(.system(size: 11.5)).foregroundStyle(.red)
                }
                if case .failed(let message) = lan.state {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Text(message).font(.system(size: 11.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func routeOrderCard(_ planner: RemoteRoutePlanner) -> some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Connection order")
                ForEach(planner.entries) { entry in
                    HStack {
                        Text("\(entry.id + 1). \(entry.route.label)").font(.system(size: 12, weight: .semibold))
                        Text(entry.route.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.muted)
                        Spacer()
                        statusBadge(entry.status)
                    }
                }
            }
        }
    }

    private func statusBadge(_ status: RouteAttemptStatus) -> some View {
        let (text, color): (String, Color) = {
            switch status {
            case .notTried: return ("Not tried", palette.muted)
            case .trying: return ("Trying…", palette.accent)
            case .connected(let ms): return (ms.map { "Connected · \(Int($0)) ms" } ?? "Connected", .green)
            case .failed(let reason): return (reason, .orange)
            }
        }()
        return Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
    }

    private var approvedPeersCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Eyebrow("Approved peers")
                    Spacer()
                    Text("Local only · code still required").font(.system(size: 11)).foregroundStyle(palette.muted)
                }
                if lan.approvedPeers.peers.isEmpty {
                    Text("No remote peers approved yet. First remote connection asks for approval.")
                        .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                } else {
                    ForEach(lan.approvedPeers.peers) { peer in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.label).font(.system(size: 12.5, weight: .semibold))
                                Text(peer.address).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.muted)
                            }
                            Spacer()
                            Text(peer.approval == .always ? "Approved" : "Once")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(palette.accent)
                            Button("Use") { addressInput = peer.address }.buttonStyle(.app)
                            Button("Remove") { lan.approvedPeers.remove(id: peer.id) }.buttonStyle(.app)
                        }
                    }
                }
            }
        }
    }

    private func connectDirect() {
        validationError = nil
        if let invite = RemoteInvite.parse(addressInput) {
            lan.joinDirect(endpoint: invite.endpoint, code: invite.code, salt: invite.salt, name: settings.values.playerName, peerLabel: peerLabelInput.isEmpty ? nil : peerLabelInput)
            return
        }
        switch RemoteEndpoint.parse(addressInput) {
        case .failure(let err):
            validationError = err.message
        case .success(let ep):
            guard let parsedCode = MatchCode(codeInput) else {
                validationError = "Enter a valid match code (for example GMB-XXXXXX)."
                return
            }
            var fallbackEP: RemoteEndpoint? = nil
            let fbTrimmed = fallbackIPInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fbTrimmed.isEmpty {
                switch RemoteEndpoint.parse(fbTrimmed) {
                case .failure(let fbErr):
                    validationError = "Fallback IP: \(fbErr.message)"
                    return
                case .success(let parsedFB):
                    fallbackEP = RemoteEndpoint(host: parsedFB.host, port: parsedFB.port ?? ep.port)
                }
            }
            lan.joinDirect(endpoint: ep, code: parsedCode, salt: nil, name: settings.values.playerName, fallbackIP: fallbackEP, peerLabel: peerLabelInput.isEmpty ? nil : peerLabelInput)
        }
    }
}

/// Explicit approval prompt for an incoming or outgoing remote peer.
struct PeerApprovalCard: View {
    let request: PendingPeerRequest
    let onApprove: (PeerApprovalKind) -> Void
    let onDecline: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Eyebrow("Approve remote peer")
                    Spacer()
                    Text("Waiting for you").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                }
                Text(request.label).font(.system(size: 14, weight: .bold))
                Text(request.address).font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.secondary)
                Text("This Mac is not on your approved list yet. The TLS-PSK match code is checked separately.")
                    .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                HStack(spacing: 8) {
                    Button("Approve") { onApprove(.always) }.buttonStyle(.app(.primary))
                    Button("Approve once") { onApprove(.once) }.buttonStyle(.app)
                    Button("Decline") { onDecline() }.buttonStyle(.app)
                }
            }
        }
    }
}

/// Compact voice-free emotes bar and remote route/latency badge during Play Together matches.
struct PlayTogetherEmoteBar: View {
    @ObservedObject var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            if model.lan.transport == .tailscaleDirect {
                Label("Tailscale", systemImage: "network")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }
            if let q = model.lan.connectionQuality, let ms = model.lan.latency {
                Text("\(q.rawValue) · \(Int(ms)) ms")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(q == .good ? .green : (q == .slow ? .orange : palette.muted))
            }
            Spacer()
            if model.lan.emotes.peerSupportsEmotes && model.settings.values.showEmotes {
                ForEach(LANEmote.allCases) { emote in
                    Button {
                        _ = model.lan.sendEmote(emote)
                    } label: {
                        Label(emote.label, systemImage: emote.symbol)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.app)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
    }
}
