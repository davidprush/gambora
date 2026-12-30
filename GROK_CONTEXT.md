# GROK_CONTEXT.md — Gambora

Public-safe orientation notes for AI coding agents and future maintainers. Start with [README.md](README.md).

## What this is

Gambora is a native 3D chess game for macOS 15+ on Apple Silicon. Current public release: `v1.4.0` (build `15`). Repository: https://github.com/davidprush/gambora

## Entrypoints

| Entrypoint | Path | Notes |
| --- | --- | --- |
| App | `Sources/GamboraApp/main.swift` | SwiftUI app, product `GamboraApp` |
| Render tool | `Sources/GamboraRenderTool/main.swift` | Developer tool: `renders`, `new`, `hud`, `rules`, `v140`, `v140gold`, `icon`, `samples` |
| DMG | `scripts/build_dmg.sh` | Builds release, signs ad hoc, writes `dist/Gambora-<version>.dmg` |

## Module map

| Module | Role |
| --- | --- |
| `GamboraCore` | Bitboard rules, Zobrist hashing, FEN and PGN |
| `GamboraAI` | Search, evaluation, hints, coach and the MLX backend |
| `GamboraNet` | Bonjour, TLS-PSK sessions, move sync, chat and invite links |
| `GamboraReplay` | PGN and JSON archive, classics, timeline, profiles and puzzles |
| `GamboraAudio` | Sound synthesis, volumes and playback |
| `GamboraRenderer` | Meshes, shaders, camera and picking |
| `GamboraUI` | Windows, Learn, floating panels, menus and settings |
| `GamboraApp` | Entry point |

## Build and test

```sh
swift build -c release -j 4
swift test
scripts/build_dmg.sh
GAMBORA_EVAL_MODE=cpu swift run GamboraApp   # force the CPU evaluator
```

## Invariants

- Rules live in `GamboraCore`. The tests replay all 18 classic games through the rules engine.
- LAN matches are peer to peer on the local network: no accounts, no server. The match code keys TLS-PSK and is never broadcast.
- Match rules (clock, hints, evaluation, takebacks) lock for both players once a LAN match opens, and unlock when the game ends.
- LAN chat is never written to disk.
- The running game is saved after every move.
- There is no neural network. Evaluation uses the PeSTO tables; MLX only accelerates Apex move ordering.
- Learning aids (coach, Learn tab and alternate analysis) stay off or follow the locked rules during an active LAN match.
- Blue is the default accent; Gold is optional.

## Theme

Gambora is a game, so visual adjustments that improve play are allowed. Keep the blurred floating panels and their contrast floor (at least 4.5 to 1).

## Local data

- `~/Library/Application Support/Gambora/Archive/` holds saved games.

## Non-goals

- No online matchmaking, accounts, rating servers or telemetry.
- No Intel support. Apple Silicon only.
- No sudo or administrator password.

## Documentation rules

- README follows Unified Native macOS README Standard v2. Keep 4 to 6 curated screenshots.
- Never publish private paths, account names, real hostnames, addresses, tokens or live match codes.
- Keep [LICENSE](LICENSE), [NOTICE](NOTICE) and [LICENSES/](LICENSES/) intact.
