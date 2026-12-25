# Changelog

## 1.1.0 (2026-12-25)

Saved games and LAN matches work with 1.0.0 in both directions.

- Clicking a legal square now always plays the move, even when another piece stands in front of that square. Hover and click share one picker, so the lit square is the one that reacts.
- A game lost on time can no longer be taken back, which only made the flag fall again
- New sounds, all computed in code, in three profiles: Classic Wood, Warm Slate and Minimal
- Settings, Audio: main volume, stereo placement, a switch and volume for each of four groups of sounds, previews and a reset
- Mute from the toolbar, the View menu or `⇧⌘M`
- Fast scrubbing in Replay Studio no longer stacks sounds
- Classics in Replay Studio: 18 famous games from 1851 to 2023 with their story and turning points, a search and filters

## 1.0.0 (2026-12-24)

First release.

- Metal board with 4x MSAA, soft shadows, reflections, ACES tone mapping and five camera presets
- Four piece sets and three boards, all generated in code
- Animated glides, knight leaps, captures, castling and promotion, with a 3D promotion picker
- Full FIDE rules, FEN and PGN import and export, undo and hints that explain the tactic
- Five AI levels, a thinking-time control and four personalities
- LAN matches over Bonjour and TLS-PSK, with six-character codes, a salt for every match, `gambora://join` invites, mutual undo and reconnect
- Claim the win, save, or play on against the computer when a LAN opponent does not come back
- Autosave after every move, and a question before a running game is given up or replaced
- Keyboard play, typed moves, VoiceOver and Reduce Motion
- Replay Studio with a move slider, move marks and Branch & Play From Here
- System, Light and Dark appearance, a full menu bar and a Settings window
