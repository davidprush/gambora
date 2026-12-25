# Gambora

A native 3D chess app for Apple Silicon Macs, written in Swift, SwiftUI and Metal.

![Gambora in play](docs/screenshots/window-play-dark.png)

- **3D board.** Retina rendering with 4x MSAA, soft shadows and reflections. Drag to orbit, pinch or scroll to zoom, and press `1` to `5` for the camera presets.
- **Five AI levels.** Novice to Apex, with four personalities and a thinking-time control for the top two.
- **Hints that explain themselves.** An arc on the board shows the move, and a note names the tactic.
- **LAN matches.** Two Macs on one network, joined by a six-character code or an invite link. There are no accounts and no server.
- **Replay Studio.** Drag through any saved game, or branch off and play on from any move.
- **Eighteen classics.** Famous games from 1851 to 2023, each with its story and turning points to jump to. Take over any position, or copy a game to your own.
- **Sound you can tune.** Three sound profiles computed in code, stereo placement, and a separate volume for moves, alerts, the clock and cues. `⇧⌘M` mutes.
- **Nothing gets lost.** The running game is saved after every move and continues at the next launch.
- **Keyboard and VoiceOver.** Arrow keys and Return play on the board, `⌘K` takes a typed move, and VoiceOver reads squares and moves. Reduce Motion is respected.

| Replay Studio | AI opponent |
| --- | --- |
| ![Replay Studio](docs/screenshots/window-replay-light.png) | ![AI opponent](docs/screenshots/window-ai-light.png) |
| **Classics** | **Audio settings** |
| ![Classics](docs/screenshots/window-replay-classics-v110-dark.png) | ![Audio settings](docs/screenshots/settings-audio-v110-light.png) |
| **LAN match** | **Pieces** |
| ![LAN match](docs/screenshots/window-lan-host-dark.png) | ![Piece settings](docs/screenshots/settings-pieces-dark.png) |

## Install

Requires macOS 15 or later on Apple Silicon.

1. Open `Gambora.dmg` and drag Gambora to Applications.
2. The app is signed ad hoc, not notarized. If macOS blocks the first launch, open System Settings, Privacy & Security, and choose Open Anyway.
3. macOS asks for local network access the first time you use LAN Match.

## Build

Requires Xcode 27 with the Metal toolchain.

```sh
swift build -c release -j 4
swift test
scripts/build_dmg.sh
```

The script writes `dist/Gambora.dmg` and `dist/Gambora.dmg.sha256`.

## How it works

| Module | Role |
| --- | --- |
| `GamboraCore` | Bitboard rules, Zobrist hashing, FEN and PGN |
| `GamboraAI` | Search, evaluation, hints and the MLX backend |
| `GamboraNet` | Bonjour, TLS-PSK sessions, move sync and invite links |
| `GamboraReplay` | PGN and JSON archive, classics, timeline and move marks |
| `GamboraAudio` | Sound synthesis, volumes and playback |
| `GamboraRenderer` | Meshes, shaders, camera and picking |
| `GamboraUI` | Windows, menus and settings |
| `GamboraApp` | Entry point |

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

### Classics

The move records are facts in the public domain. The stories and notes were written for Gambora. The tests replay every move of all 18 games through the rules engine.

### LAN security

The match code, such as `GMB-4829KX`, keys the TLS connection through PBKDF2 with 600,000 rounds. Every match has its own random salt, which travels in the Bonjour record. The code itself is never broadcast.

After five wrong codes an open match gets a new code and salt. A running match turns new callers away for 30 seconds instead.

The code is short enough to read aloud, so someone who records the traffic could still guess it offline with enough computing power. Use it on networks you trust.

To find out whether macOS allows local network access, Gambora briefly announces a `_gambora-probe._tcp` service with a random name. macOS gives no other reliable sign while its permission dialog is open.

## License

[MIT](LICENSE). Third-party code, including the code MLX carries, is listed in [NOTICE](NOTICE). The full license texts are in [LICENSES](LICENSES) and inside the app.
