import GamboraCore
import GamboraReplay
import SwiftUI

/// Shared family game album inside Replay Studio (local only, offline).
struct FamilyAlbumView: View {
    @ObservedObject var replay: ReplayModel
    @State private var editingNoteID: UUID?
    @State private var noteDraft = ""
    @Environment(\.palette) private var palette

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow("Family album")
                        Text("Games played together").font(.system(size: 15, weight: .bold))
                    }
                    Spacer()
                    Toggle("Favourites", isOn: $replay.favouritesOnly)
                        .toggleStyle(.button)
                        .font(.system(size: 11.5, weight: .semibold))
                }

                if replay.familyGames.isEmpty {
                    Text(replay.favouritesOnly
                         ? "No favourite family games yet. Star any game to pin it here."
                         : "Play a Pass & Play or remote family match to see it in your shared album.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.muted)
                        .padding(.vertical, 12)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(replay.familyGames) { item in
                                gameRow(item)
                            }
                        }
                    }
                }
            }
        }
    }

    private func gameRow(_ item: ArchivedGame) -> some View {
        let selected = replay.current?.id == item.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    replay.open(item.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.title).font(.system(size: 13, weight: .semibold))
                            if item.isRemoteMatch == true {
                                Text("Tailscale").font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(palette.accent.opacity(0.18), in: Capsule())
                            }
                        }
                        HStack(spacing: 6) {
                            Text(item.date, style: .date)
                            Text("·")
                            Text(item.result)
                            if let odds = item.odds, odds.isHandicap {
                                Text("· \(odds.kind.title)")
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(palette.muted)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    replay.toggleFavourite(for: item.id)
                } label: {
                    Image(systemName: item.isFavourite == true ? "star.fill" : "star")
                        .foregroundStyle(item.isFavourite == true ? palette.gold : palette.muted)
                }
                .buttonStyle(.plain)
                .help("Toggle favourite")
            }

            if editingNoteID == item.id {
                HStack(spacing: 6) {
                    TextField("Add a short note…", text: $noteDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                    Button("Save") {
                        replay.setFamilyNote(noteDraft, for: item.id)
                        editingNoteID = nil
                    }
                    .buttonStyle(.app(.primary))
                }
            } else {
                HStack {
                    if let note = item.familyNote, !note.isEmpty {
                        Text("“\(note)”").font(.system(size: 11.5)).foregroundStyle(palette.secondary)
                    } else {
                        Text("No note yet").font(.system(size: 11)).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    Button(item.familyNote == nil ? "Add note" : "Edit note") {
                        noteDraft = item.familyNote ?? ""
                        editingNoteID = item.id
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.accent)
                }
            }
        }
        .padding(10)
        .background(selected ? palette.accent.opacity(0.14) : palette.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? palette.accent : palette.border))
    }
}
