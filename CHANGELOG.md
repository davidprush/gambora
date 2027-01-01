# Changelog

## 1.5.1 (2026-12-31)

Builds 18 and 19. Consolidates the macOS menu bar.

- The menu bar now has seven menus: Gambora, File, Edit, View, Game, Window and Help
- Settings… (`⌘,`) moves to the Gambora app menu, alongside a Settings Sections submenu
- File holds New Game… and the commands for opening, importing and exporting games and PGN
- Edit holds Undo Move, Enter Move… and Copy Position (FEN)
- View holds board appearance and a Camera submenu
- Game holds AI, Multiplayer and Replay submenus; Replay adds Playback Speed
- Every existing command keeps its keyboard shortcut
- Help restores the standard Gambora Help item (`⌘?`)

## 1.5.0 (2026-12-31)

Builds 16 and 17. Play across networks and family features.

- Play over Tailscale: Gambora tries a matching local Bonjour game first, then the Tailscale address and an optional fallback address, and shows an error if all routes fail
- Remote peers require approval, once or always; approved peers are stored locally and still need the match code
- Plain-text remote invites and connection quality during a match
- Family album in Replay Studio, with favourites and local notes
- Play Together emotes, voice-free, in both the classic layout and the fullscreen board
- Handicap suggestions for Pass & Play between two profiles, applied only when accepted
- Older saved profiles and games continue to load

## 1.4.0 (2026-12-29)

Learn & Play Together. Settings and saved games from 1.0.0 through 1.3.0 keep working. Blue is the default accent.

- Coach mode, backed by the engine: Off, Quiet (labels a move after it is played) or Guided (pauses before a serious blunder and suggests a safer idea)
- A three-step hint ladder: a question, the piece to look at, then the move and why it works
- Learn tab with 24 built-in puzzles (6 starter puzzles and one from each of the 18 classics), an optional Daily 3, and personal puzzles from finished games
- Pass & Play for two people on one Mac, with optional auto-rotate so the board faces the player to move
- Odds games: one side can start without the f-pawn, the queenside knight or the queenside rook
- Up to four local family profiles, with achievements
- Post-game review in Replay Studio: an evaluation graph you can click, mark counts and turning points
- Explorer piece set and Foreststone board
- Accent colour: Blue by default, Gold optional in Settings, Appearance
- During an active LAN match the Learn tab stays closed, and coach help follows the match rules

## 1.3.0 (2026-12-25)

Settings, saved games and LAN matches of 1.0.0, 1.1.0 and 1.2.0 keep working. Local games and games against the computer are unchanged.

- Match rules: the host sets the clock, hints, live evaluation and takebacks before a LAN match opens. They lock for both players and cannot change during the game.
- Hints, evaluation and takebacks are off by default in new LAN matches
- Clocks with seconds per move: 3+2, 10+5 and 15+10, next to 5+0, 10+0, 30+0 and no clock
- Players see the locked rules in Nearby Games before they join. During the match the rules stand on the board in both layouts.
- Locked aids are off everywhere: buttons, menus, shortcuts and the engine behind them. When the game is over, it can be analysed freely.
- Both Macs refuse a copy of the match with other rules, a takeback that was not allowed, and a clock with more time than was given out
- A match that starts with other rules than it announced is not joined
- With an older version on the other Mac the match still works. Gambora says that the other side cannot lock its aids, and neither side gets an increment.

## 1.2.0 (2026-12-25)

Settings, saved games and LAN matches of 1.0.0 and 1.1.0 keep working. The classic layout is still the default and looks as before.

- Fullscreen Board: press `F`, use the button in the tab bar or the View menu, and the board fills the window with floating panels over it. Gambora remembers the last layout.
- Ten panels to drag, roll up to the title bar, minimize to a tray at the bottom, or hide. They snap to the window and to each other within 12 points, and `⌥` places them freely.
- Closed panels come back from the launcher, the tray, the View menu or `⌥⌘1` to `⌥⌘9`
- Opacity from 20 to 100% and background blur from 0 to 30 points for each panel, with Clear, Frosted and Solid presets. Text stays readable at every setting, and Reduce Transparency makes panels solid.
- Layouts: Classic Docked, Immersive, Tactical and Broadcast / Demo, plus Reset Layout
- Settings has a HUD page
- LAN Chat between both players, over the encrypted connection of the match. Messages can have 500 characters, wait while a lost connection comes back, and are gone when the match is.
- Players on 1.0.0 and 1.1.0 can still join and be joined. Chat stays off in those matches.
- The disk image carries its version in the name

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
