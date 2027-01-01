# Gambora

> **Gambora is a native 3D chess game for Apple Silicon Macs, built with Swift, SwiftUI and Metal, with five AI levels, Learn & Play tools, a Replay Studio, eighteen classic games and encrypted matches between two Macs, on a local network or over Tailscale.**

![Version](https://img.shields.io/github/v/release/davidprush/gambora?label=version)
![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000)
![Swift](https://img.shields.io/badge/Swift-6%20%7C%20SwiftUI-F05138)
![License](https://img.shields.io/github/license/davidprush/gambora)

![Gambora 1.5.1 in play, Dark: the consolidated menu bar above the 3D board, evaluation and move list](docs/screenshots/gambora-1.5.1-play-dark.png)

## At a Glance

| Field | Value |
| --- | --- |
| Current Release | `v1.5.1` (build `19`) |
| Platform | macOS 15+ (Apple Silicon / `arm64` only) |
| Stack | Swift 6, SwiftUI, Metal (userland, no Python or sudo) with MLX for the Apex evaluator |
| CLI Helper | None. `GamboraRenderTool` is a developer render tool, not installed with the app |
| Local Data | `~/Library/Application Support/Gambora/` (saved games in `Archive/`, plus local profiles and personal puzzles) |
| License | MIT, plus inherited third-party licenses (see [LICENSE](LICENSE), [NOTICE](NOTICE) and [LICENSES](LICENSES)) |

## Why Gambora

Gambora brings a chess board you can orbit in 3D together with a strong local opponent, learning tools, a study library and fair LAN play, without a Gambora account or a browser. Two people can play on one local network, or across networks with Tailscale; two people can also share one Mac, or one person can study and play the AI. It is not an online chess service: there is no internet matchmaking, no rating server and no telemetry.

## Features

- **3D board.** Retina rendering with 4x MSAA, soft shadows and reflections. Drag to orbit, pinch or scroll to zoom, and press `1` to `5` for the camera presets.
- **Five AI levels.** Novice to Apex, with four personalities and a thinking-time control for the top two.
- **Coach mode.** Off, Quiet or Guided. The coach uses the engine's own analysis: Quiet labels a move after it is played, and Guided pauses before a serious blunder and suggests a safer idea.
- **Hint ladder.** A three-step hint from the engine: a question, then the piece to look at, then the move and why it works.
- **Learn.** 24 built-in puzzles (6 starter puzzles and one from each of the 18 classics), an optional Daily 3, and personal puzzles saved from finished games.
- **Pass & Play.** Two people share one Mac. The board can turn to face the player to move, and odds games can start one side without a pawn, a knight or a rook.
- **Family profiles.** Up to four local profiles, with achievements and progress that stay on the Mac.
- **Post-game review.** Replay Studio draws an evaluation graph you can click to jump to a move, with mark counts and turning points.
- **Piece sets and boards.** The Explorer piece set and the Foreststone board, beside the earlier sets. Blue is the default accent; Gold is optional in Settings, Appearance.
- **Fullscreen board.** Press `F` and the board fills the window. Ten floating panels can be dragged, rolled up, minimized or hidden, each with its own opacity and blur.
- **LAN matches.** Two Macs on one network, joined by a six-character code or an invite link. There are no accounts and no server.
- **Play over Tailscale.** Connect to another Mac by its Tailscale name or address. Gambora tries the matching local Bonjour game first, then Tailscale, with an optional fallback address. You approve remote peers, for one match or permanently; the match code is still required.
- **Family album.** Replay Studio collects games played together, including Pass & Play and remote matches. Star favourites and add short notes. The album is stored locally.
- **Play Together emotes.** Send six voice-free emotes during a match: Wave, Smile, Clap, Good game, Star and Cheer. The emote bar is available in the classic layout and on the fullscreen board.
- **Handicap suggestions.** After several Pass & Play games between two profiles, Gambora can suggest pawn, knight or rook odds, or easing existing odds. A suggestion changes the next game only if you choose Apply.
- **Menu bar.** Seven menus: **Gambora | File | Edit | View | Game | Window | Help**. Settings… (`⌘,`) is in the Gambora menu, and Help contains Gambora Help (`⌘?`).
- **Fair play.** The host sets the clock, hints, evaluation and takebacks before a LAN match opens. Then the rules are locked for both players until the game is over. Learning aids stay off during an active LAN match: the Learn tab is closed, and coach help follows the match rules.
- **LAN chat.** Talk to the other player during a match. Messages stay between the two Macs and end with the match.
- **Replay Studio.** Drag through any saved game, or branch off and play on from any move.
- **Eighteen classics.** Famous games from 1851 to 2023, each with its story and turning points to jump to. Take over any position, or copy a game to your own.
- **Sound you can tune.** Three sound profiles computed in code, stereo placement, and a separate volume for moves, alerts, the clock and cues. `⇧⌘M` mutes.
- **Nothing gets lost.** The running game is saved after every move and continues at the next launch.
- **Keyboard and VoiceOver.** Arrow keys and Return play on the board, `⌘K` takes a typed move, and VoiceOver reads squares and moves. Reduce Motion is respected.

## Screenshots

| Play (Light) | Game menu (Light) |
| --- | --- |
| ![Play with the consolidated menu bar, Light](docs/screenshots/gambora-1.5.1-play-light.png) | ![Game menu with AI, Multiplayer and Replay submenus, Light](docs/screenshots/gambora-1.5.1-game-menu-light.png) |
| **Play over Tailscale (Light)** | **Family album (Dark)** |
| ![Tailscale connection screen with a sample approved peer, Light](docs/screenshots/gambora-1.5.1-tailscale-connect-light.png) | ![Family album in Replay Studio, Dark](docs/screenshots/gambora-1.5.1-family-album-dark.png) |
| **Fullscreen board with emotes (Dark)** | |
| ![Fullscreen board with Play Together emotes, Dark](docs/screenshots/gambora-1.5.1-fullscreen-emotes-dark.png) | |

These images are offscreen renders of the app with its menu bar drawn above the window.

## Requirements & Installation

Requires macOS 15.0 or later on Apple Silicon (`arm64`).

### Download the DMG (Recommended)

1. Download `Gambora-1.5.1.dmg` and its checksum from the [latest release](https://github.com/davidprush/gambora/releases/latest).
2. Verify the checksum, then open the DMG and drag Gambora to Applications.
3. The app is signed ad hoc, not notarized. If macOS blocks the first launch, open System Settings, Privacy & Security, and choose Open Anyway.
4. macOS asks for local network access the first time you use LAN Match.

### Build from Source

Requires Xcode 27 with the Metal toolchain.

```sh
swift build -c release -j 4
swift test
scripts/build_dmg.sh
```

The script writes `dist/Gambora-1.5.1.dmg` and its `.sha256` file.

## Quick Start & Usage

1. Open Gambora. The **Play** tab starts a game against the built-in AI.
2. Click a piece, then a highlighted square. Drag to orbit the board.
3. Press **Hint** to see a suggested move drawn as an arc, or open **Learn** for guided puzzles.
4. Open **LAN Match** to host a game for another Mac on the same network, or switch to **Tailscale** to play across networks. Open **Replay Studio** to step through a saved game or the family album.
5. Use `⌘,` for Settings…, or **Help > Gambora Help** (`⌘?`).

Expected result: the status line reads `White to move · Move 1` at the start of a new game, the move list fills as moves are played, and the running game is restored at the next launch.

To force the CPU evaluator instead of MLX when running from source:

```sh
GAMBORA_EVAL_MODE=cpu swift run GamboraApp
```

## Architecture & Repository Layout

Gambora is a modular SwiftPM package. Rules, search, networking, replay, audio and rendering are separate targets, and only `GamboraUI` and `GamboraApp` own windows.

```text
.
├── README.md              This file
├── CONTRIBUTING.md        How to propose changes
├── GROK_CONTEXT.md        Orientation notes for AI coding agents
├── CHANGELOG.md           Release history
├── LICENSE, NOTICE        MIT license and third-party attribution
├── LICENSES/              Full third-party license texts (including MLX components)
├── Package.swift          Swift package: modules and dependencies
├── Resources/             App resources
├── Sources/
│   ├── GamboraCore/       Bitboard rules, Zobrist hashing, FEN, PGN and odds
│   ├── GamboraAI/         Search, evaluation, hints, coach and the MLX backend
│   ├── GamboraNet/        Bonjour, Tailscale routes, peer approval, TLS-PSK, chat and emotes
│   ├── GamboraReplay/     Archive, family album, classics, profiles, handicaps and puzzles
│   ├── GamboraAudio/      Sound synthesis, volumes and playback
│   ├── GamboraRenderer/   Meshes, shaders, camera and picking
│   ├── GamboraUI/         Windows, Learn, floating panels, menus and settings
│   │   ├── Commands.swift     Menu bar commands
│   │   └── MenuSpec.swift     Menu structure and keyboard shortcuts
│   ├── GamboraApp/        Entry point
│   └── GamboraRenderTool/ Developer tool that renders review pictures and the icon
├── Tests/GamboraTests/    Unit tests (268: 267 pass, 1 opt-in skip), including replays of all 18 classics
├── docs/screenshots/      Screenshots used in this README
└── scripts/build_dmg.sh   Builds, signs ad hoc and packs the DMG
```

### AI

| Level | Search |
| --- | --- |
| Novice | Depth 2 |
| Casual | Depth 3, alpha-beta |
| Club | Depth 4, move ordering |
| Master | Iterative PVS, quiescence and a transposition table |
| Apex | Master's search, with its first moves ordered by the evaluator |

Every level judges positions with the published PeSTO tables of piece and square values. There is no neural network. Apex also scores its first moves with these tables, on the GPU through MLX or in plain Swift, and the app shows which one is in use. Set `GAMBORA_EVAL_MODE=cpu` to force the CPU path.

Master and Apex search until the thinking time is up. A low clock shortens it, and a single legal move is played at once. The ratings shown in the app are design targets, not measured results.

### Learn & Play

Coach mode reads the position with the same engine used for hints. Quiet mode labels a move after it is played. Guided mode can hold a serious blunder and offer another move.

The hint ladder has three steps: a question about the position, a nudge toward the piece to consider, and the move with the reason.

The Learn tab holds 24 built-in puzzles, an optional Daily 3, and personal puzzles taken from a finished game. Family Progress keeps up to four local profiles and their achievements.

Pass & Play is for two people on one Mac. Auto-rotate turns the board toward the player to move. Odds can remove the f-pawn, the queenside knight or the queenside rook from one side.

During an active LAN match the Learn tab stays closed, and coach explanations follow the hints rule of that match.

### Classics

The move records are facts in the public domain. The stories and notes were written for Gambora. The tests replay every move of all 18 games through the rules engine.

### Fullscreen board and panels

| Keys | Action |
| --- | --- |
| `F` | Fullscreen board or classic layout |
| `⌥⌘1` to `⌥⌘9` | Show or hide a panel |
| `⌥⌘L` | Panel launcher |
| `⌥⌘0` | Reset the layout |
| `⇧⌘F` | Flip the board |
| `⌃⌘F` | macOS full screen |

Drag a panel by its title bar and double-click the bar to roll it up. Panels snap to the window and to each other within 12 points. Hold `⌥` to place one freely.

The renderer draws the blur itself, in the same frame as the board behind it. It also limits how bright or dark the picture behind a panel may get, so text keeps a contrast of at least 4.5 to 1 at any opacity.

### Match rules

| Rule | Choices | Default |
| --- | --- | --- |
| Clock | None, 3+2, 5+0, 10+0, 10+5, 15+10, 30+0 | 10+0 |
| Hints | Off, On | Off |
| Live evaluation | Off, On | Off |
| Takebacks | Off, Ask first | Off |

A clock such as 10+5 gives each side ten minutes, and five seconds after each of its moves.

The rules are part of the match itself and travel in the Bonjour record, so a guest sees them before joining. Each Mac keeps the rules it started with and ignores a copy of the match that differs. Without takebacks, neither Mac asks for one, grants one or accepts a shorter game.

The locks end with the game. They cover Gambora on both Macs, not other software a player may run.

Versions before 1.3 do not know the rules. A match with one still works, but Gambora says that the other Mac cannot lock its aids, and neither side gets an increment.

### Menu bar

| Menu | Contents |
| --- | --- |
| **Gambora** | About, Settings… (`⌘,`), Settings Sections, Services, Hide and Quit |
| **File** | New Game… (`⌘N`), Replay Studio, Classics, My Games, Import PGN… (`⌘O`), Export PGN… (`⌘E`) and Close |
| **Edit** | Undo Move (`⌘U`), Enter Move… (`⌘K`), Copy Position (FEN) and standard text editing |
| **View** | Fullscreen board, HUD panels and layouts, board appearance, and the **Camera** submenu |
| **Game** | Hint, Offer Draw, Resign…, and the **AI**, **Multiplayer** and **Replay** submenus |
| **Window** | Standard macOS window controls |
| **Help** | Gambora Help (`⌘?`, which is `⌘⇧/`) |

### Play over Tailscale

Install and connect Tailscale on both Macs; Gambora does not install or configure it. The host starts a match and can copy a plain-text remote invite containing the host address. The guest opens **LAN Match**, selects **Tailscale**, and enters the address and match code.

Gambora first tries a nearby Bonjour game only if it matches the requested peer. If that route is unavailable or fails, it tries the Tailscale address, then the optional fallback address. If every route fails, the connection screen shows the error. Remote connections require peer approval (once or always), and approved peers can be removed from the same screen. The encrypted connection still uses the match code.

### Family games

Pass & Play games and remote family matches appear in **Replay Studio > Family**. Use the star to mark a favourite and add a note to remember a moment. The album, favourites and notes stay on the Mac.

For Pass & Play between two local profiles, Gambora reviews up to the six most recent games once there are at least three. If one player is winning much more often, it suggests odds for the next game. Choosing **Apply** fills in the suggested odds; otherwise the selected settings stay as they are.

### LAN chat

Chat uses the encrypted connection of the match and is never written to disk. A message can have 500 characters, and a player can send five in ten seconds. Up to 20 messages wait while the connection is down, and each one is shown once.

Both Macs list `chat` in the first message of a connection. If one of them runs 1.0.0 or 1.1.0, the match works as before and chat stays off.

### LAN security

The match code, such as `GMB-4829KX`, keys the TLS connection through PBKDF2 with 600,000 rounds. Every match has its own random salt, which travels in the Bonjour record. The code itself is never broadcast.

After five wrong codes an open match gets a new code and salt. A running match turns new callers away for 30 seconds instead.

The code is short enough to read aloud, so someone who records the traffic could still guess it offline with enough computing power. Use it on networks you trust.

To find out whether macOS allows local network access, Gambora briefly announces a `_gambora-probe._tcp` service with a random name. macOS gives no other reliable sign while its permission dialog is open.

## Configuration

- Game options (AI level, personality, pieces, board style, accent, sound and panel layout) are set in the app, in Settings (**Gambora > Settings…**, `⌘,`) and on the game panels.
- Blue is the default accent. Gold is an optional accent in Settings, Appearance.
- `GAMBORA_EVAL_MODE=cpu` forces the CPU evaluator for Apex's move ordering.
- Saved games live in `~/Library/Application Support/Gambora/Archive/`. Local profiles and personal puzzles are stored beside them.
- To remove Gambora, quit it, move the app to the Trash, and delete `~/Library/Application Support/Gambora/` if you also want to remove saved games.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for coding standards, test requirements, and privacy rules. Notes for AI coding agents are in [GROK_CONTEXT.md](GROK_CONTEXT.md).

## Roadmap & Acknowledgments

- **History:** see [CHANGELOG.md](CHANGELOG.md) for 1.0.0 through 1.5.1 (LAN matches, floating HUD panels, locked match rules, Learn & Play, Play over Tailscale, and the consolidated menu bar).
- **Acknowledgments:** the PeSTO piece-square tables, and third-party code including the components MLX carries, are listed in [NOTICE](NOTICE). Full license texts are in [LICENSES](LICENSES) and inside the app.

## License

Gambora is licensed under the [MIT License](LICENSE). Third-party components, including MLX and the libraries it carries, remain under their own licenses; see [NOTICE](NOTICE) and the 24 license texts in [LICENSES](LICENSES).
