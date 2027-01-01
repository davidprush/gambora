# GROK_CONTEXT.md — Gambora

Public-safe orientation notes for AI coding agents and future maintainers. Start with [README.md](README.md).

## What this is

Gambora is a native 3D chess game for macOS 15+ on Apple Silicon. Current release: `v1.5.1` (build `19`, macOS 15.0 minimum, `arm64`). Repository: https://github.com/davidprush/gambora

## Entrypoints

| Entrypoint | Path | Notes |
| --- | --- | --- |
| App | `Sources/GamboraApp/main.swift` | SwiftUI app, product `GamboraApp` |
| Render tool | `Sources/GamboraRenderTool/main.swift` | Developer tool: `renders`, `new`, `hud`, `rules`, `v140`, `v140gold`, `v150`, `icon`, `samples` |
| DMG | `scripts/build_dmg.sh` | Builds release, signs ad hoc, writes `dist/Gambora-<version>.dmg` |

## Module map

| Module | Role |
| --- | --- |
| `GamboraCore` | Bitboard rules, Zobrist hashing, FEN, PGN and handicaps |
| `GamboraAI` | Search, evaluation, hints, coach and the MLX backend |
| `GamboraNet` | Bonjour, Tailscale routing, approved peers, TLS-PSK sessions, move sync, chat, emotes and invite links |
| `GamboraReplay` | PGN and JSON archive, family album, classics, timeline, profiles, handicap suggestions and puzzles |
| `GamboraAudio` | Sound synthesis, volumes and playback |
| `GamboraRenderer` | Meshes, shaders, camera and picking |
| `GamboraUI` | Windows, Learn, family album, remote connection panel, floating panels, menus and settings |
| `GamboraApp` | Entry point and developer menu rendering hook |
| `GamboraRenderTool` | Developer-only renderer for review images and the app icon |

## Build and test

```sh
swift build -c release -j 4
GAMBORA_EVAL_MODE=cpu swift test -j 2   # 268 tests: 267 pass, 1 opt-in skip
scripts/build_dmg.sh                     # dist/Gambora-1.5.1.dmg
GAMBORA_EVAL_MODE=cpu swift run GamboraApp   # force the CPU evaluator
```

## Menu bar

The menu bar is exactly **Gambora | File | Edit | View | Game | Window | Help**.

- `Sources/GamboraUI/Commands.swift` defines the SwiftUI commands.
- `Sources/GamboraUI/MenuSpec.swift` holds the shared shortcut specifications, the previous-to-current command mapping and the standard Help item.
- `Tests/GamboraTests/MenuConsolidationTests.swift` checks the menu order, command locations, unchanged shortcuts and unique key equivalents.
- Gambora app menu: the standard Settings scene provides **Settings…** (`⌘,`), preceded by the Settings Sections submenu.
- File: new games, Replay Studio, game collections and PGN import/export. Edit: undo move, enter move and copy position.
- View: appearance, HUD and the Camera submenu. Game: game actions plus AI, Multiplayer and Replay submenus.
- Window and Help are the standard system menus. Leave SwiftUI's Help group in place so **Gambora Help** (`⌘?`) uses AppKit's `showHelp:`.
- When changing a menu, update both the commands and `GamboraMenuSpec`, and keep existing shortcuts unless the change requires otherwise.

## Invariants

- Connections to a remote peer try a matching local Bonjour game first, then the Tailscale address, then an optional fallback address. Exhausting all routes ends in a failed state.
- Remote peers must be approved by the user. Approval never replaces the match code. Approved peers stay on the local Mac.
- Remote addresses are not placed in `gambora://` links.
- Emotes are optional and negotiated between peers; older peers can still play.
- The family album, favourites and notes are local. A handicap suggestion is applied only when the user accepts it.
- Saved games, settings and profiles from earlier versions must remain readable.

- Rules live in `GamboraCore`. The tests replay all 18 classic games through the rules engine.
- Matches are peer to peer on the local network or over a user-managed Tailscale connection: no Gambora accounts and no Gambora server. The match code keys TLS-PSK and is never broadcast.
- Match rules (clock, hints, evaluation, takebacks) lock for both players once a LAN match opens, and unlock when the game ends.
- LAN chat is never written to disk.
- The running game is saved after every move.
- The five available AI levels use PeSTO tables for evaluation; MLX accelerates Apex move ordering.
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
