import GamboraCore
import GamboraNet
import SwiftUI

/// Messages between the two players of a LAN match.
struct LANChatPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var chat: LANChatModel
    @FocusState private var isFocused: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(model.side == .white ? Color(hex: 0x15171C) : Color(hex: 0xF4F1E8))
                    .overlay(Circle().strokeBorder(model.side == .white ? palette.gold : palette.border, lineWidth: 1.5)).frame(width: 11, height: 11)
                Text("\(model.lanOpponent) · \(model.side.other.name)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 6)
                LANLink(model: model)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            line
            messages
            line
            composer
        }
        .onChange(of: isFocused) { model.isTyping = isFocused }
        .onDisappear { model.isTyping = false }
    }

    private var line: some View { Rectangle().fill(palette.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.09)).frame(height: 1) }

    @ViewBuilder private var messages: some View {
        if chat.entries.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: chat.peerSupportsChat ? "bubble.left.and.bubble.right" : "bubble.left.and.exclamationmark.bubble.right").font(.system(size: 22)).foregroundStyle(palette.secondary)
                Text(chat.peerSupportsChat ? "Say hello to \(model.lanOpponent)." : model.link.isUp ? LANChatRefusal.unsupported.message : LANChatRefusal.offline.message)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary).multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(Array(chat.entries.enumerated()), id: \.element.id) { index, entry in
                            let before = index > 0 ? chat.entries[index - 1] : nil
                            let isLater = before.map { entry.time.timeIntervalSince($0.time) > 180 } ?? true
                            if isLater { Text(entry.time.formatted(date: .omitted, time: .shortened)).font(.system(size: 10.5)).foregroundStyle(palette.secondary).padding(.top, index == 0 ? 0 : 5) }
                            Bubble(entry: entry, name: !entry.isMine && (isLater || before?.isMine == true) ? model.lanOpponent : nil, isLast: entry.id == chat.entries.last { $0.isMine }?.id).id(entry.id)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 9)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: chat.entries.last?.id) { if let last = chat.entries.last?.id { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var composer: some View {
        let count = chat.draft.count, isOpen = chat.peerSupportsChat
        return VStack(spacing: 6) {
            HStack(spacing: 7) {
                TextField("Message \(model.lanOpponent)", text: $chat.draft)
                    .textFieldStyle(.plain).font(.system(size: 12.5)).focused($isFocused)
                    .onSubmit {
                        chat.send()
                        isFocused = true
                    }
                    .onExitCommand { isFocused = false }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(palette.inset.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isFocused ? palette.accent : palette.secondary.opacity(0.35)))
                    .accessibilityLabel("Message")
                Button("Send") { chat.send() }
                    .buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 13).frame(height: 30)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .opacity(chat.draft.isEmpty || count > LANChatRules.characters ? 0.5 : 1)
                    .disabled(chat.draft.isEmpty || count > LANChatRules.characters)
            }
            .disabled(!isOpen)
            .opacity(isOpen ? 1 : 0.5)
            HStack(spacing: 8) {
                if let refusal = chat.refusal { Text(refusal.message).foregroundStyle(palette.red) } else if count > 400 {
                    Text("\(count) of \(LANChatRules.characters)").monospacedDigit().foregroundStyle(count > LANChatRules.characters ? palette.red : palette.secondary)
                } else { Text("Stays on this network").foregroundStyle(palette.secondary) }
                Spacer(minLength: 0)
                Button(chat.isMuted ? "Unmute" : "Mute") { chat.isMuted.toggle() }.help(chat.isMuted ? "Play a sound for new messages" : "No sound for new messages")
                Button("Clear") { chat.clear() }.help("Empties the chat on this Mac only").disabled(chat.entries.isEmpty)
            }
            .buttonStyle(.plain).font(.system(size: 10.5, weight: .medium)).foregroundStyle(palette.link).lineLimit(1)
        }
        .padding(10)
    }
}

private struct Bubble: View {
    let entry: LANChatEntry
    let name: String?
    /// The state of delivery stands under the last message of the player.
    let isLast: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: entry.isMine ? .trailing : .leading, spacing: 2) {
            if let name { Text(name).font(.system(size: 10.5)).foregroundStyle(palette.secondary).lineLimit(1).padding(.leading, 3) }
            Text(entry.text).font(.system(size: 12.5)).foregroundStyle(entry.isMine ? Color.white : palette.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(entry.isMine ? palette.accent : palette.raised.opacity(0.92), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .frame(maxWidth: 216, alignment: entry.isMine ? .trailing : .leading)
            if entry.isMine, entry.delivery == .queued || isLast {
                Text(entry.delivery == .queued ? "Waiting for the connection" : entry.delivery == .sent ? "Sent" : "Delivered").font(.system(size: 10)).foregroundStyle(palette.secondary).padding(.trailing, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: entry.isMine ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.isMine ? "You" : name ?? "The other player"): \(entry.text)")
    }
}
