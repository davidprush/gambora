# Gambora

A native 3D chess app for Apple Silicon Macs, written in Swift, SwiftUI and Metal.

![Gambora in play](docs/screenshots/window-play-dark.png)

- **3D board.** Retina rendering with 4x MSAA, soft shadows and reflections. Drag to orbit, pinch or scroll to zoom, and press `1` to `5` for the camera presets.
- **Five AI levels.** Novice to Apex, with four personalities and a thinking-time control for the top two.
- **Hints that explain themselves.** An arc on the board shows the move, and a note names the tactic.
- **LAN matches.** Two Macs on one network, joined by a short code or an invite link. There are no accounts and no server.
- **Replay Studio.** Drag through any saved game, or branch off and play on from any move.

| Replay Studio | AI opponent |
| --- | --- |
| ![Replay Studio](docs/screenshots/window-replay-light.png) | ![AI opponent](docs/screenshots/window-ai-light.png) |
| **LAN match** | **Pieces** |
| ![LAN match](docs/screenshots/window-lan-start-dark.png) | ![Piece settings](docs/screenshots/settings-pieces-dark.png) |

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
| `GamboraReplay` | PGN and JSON archive, timeline and move marks |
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
| Apex | Master's search, with its first moves ordered by a policy and value evaluator |

The Apex evaluator is one small linear layer that holds the published PeSTO values. It is not a trained deep network. It runs on the GPU through MLX, or in plain Swift when MLX is unavailable. Set `GAMBORA_EVAL_MODE=cpu` to force the CPU path. The ratings shown in the app are design targets, not measured results.

### LAN security

The match code keys the TLS connection. It is short so that it can be read aloud, which means someone who records the traffic could guess it offline with enough computing power. Use it on networks you trust.

## License

[MIT](LICENSE). Third-party licenses are listed in [NOTICE](NOTICE).
