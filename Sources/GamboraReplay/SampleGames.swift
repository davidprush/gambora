import Foundation
import GamboraAI
import GamboraCore

/// Demonstration games played by the app's own engine. All players and events are fictional.
/// Written by: GamboraRenderTool samples Sources/GamboraReplay/SampleGames.swift
public enum SampleGames {
    public static let all: [ArchivedGame] = [
        sample("5A1E0001-0000-4000-8000-000000000001", "2026-12-21", "Rowan Vale", "Mira Oduya", "Lantern Cup (demo)",
               "e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6 d3 d6 O-O Na5 Bxf7+ Kxf7 b4 Bd7 bxc5 Kg8 Be3 b6 cxd6 cxd6 Nbd2 Qc7 Qc2 Ng4 Bg5 h6 Bh4 g5 Bg3 Rc8 Rac1 Be6 d4 Bc4 Nxc4 Nxc4 h3 Nf6 Rfd1 a5 a4 Qe7 Rb1 Nh5 Bh2 Qf7 Qa2 Nf4 Bxf4 exf4 Rb5 Qc7 Nd2 Kg7 Nxc4 Qxc4 Qb1 Qxa4 Rxb6 Rhd8 Rc1 Qa3 Rb7+ Kf6 e5+ dxe5 dxe5+ Ke6 Qb6+ Rd6 Qxd6+ Qxd6 exd6 Kxd6 Rh7 a4 Rxh6+ Ke7 c4 Rb8 Ra6 Rb4 c5 f3 c6 Rb8 c7 Rc8 Rxa4 fxg2 Kxg2 Ke6 Rd4 Ke7 Rd5 Ke8 Rc6 Ke7 Kf3 Rf8+ Kg4 Rc8 Kxg5 Ke8 Kf6 Rxc7 Rxc7 Kf8 Rd8#",
               [42, -8, 20, 44, 44, 26, 28, 28, 43, -33, 30, 7, 74, 43, 48, 48, 113, 110, 115, 129, 130, 122, 138, 126, 107, 114, 99, 106, 124, 124, 149, 158, 145, 153, 157, 172, 196, 187, 181, 181, 170, 166, 167, 171, 173, 174, 165, 153, 157, 172, 159, 178, 187, 193, 224, 232, 215, 140, 154, 164, 170, 178, 176, 184, 223, 288, 277, 330, 336, 235, 540, 526, 550, 559, 559, 559, 578, 586, 586, 580, 576, 584, 687, 733, 733, 737, 882, 901, 903, 912, 922, 985, 985, 1021, 1001, 1025, 1025, 1021, 1025, 1042, 1042, 1049, 1054, 1080, 1061, 1123, 29995, 29996, 29997, 29998, 29999, 30000],
               [12: .brilliant, 69: .blunder, 85: .mistake, 105: .blunder]),
        sample("5A1E0001-0000-4000-8000-000000000002", "2026-12-19", "Ines Halloran", "Teo Marchetti", "Harbour Open (demo)",
               "d4 d5 c4 e6 Nc3 Nf6 Bg5 Be7 e3 O-O Nf3 Nc6 Bd3 Nb4 O-O Nxd3 Qxd3 h6 Bf4 Bd7 Ne5 dxc4 Qxc4 Rc8 Rad1 Bd6 Qb3 b6 e4 Re8 Rfe1 Ng4 Nb5 Qf6 g3 Bxe5 dxe5 Qe7 Na3 g5 Qf3 Nxf2 Kxf2 gxf4 gxf4 Ba4 Rc1 Rcd8 Nc4 b5 Ne3 Rd2+ Re2 Rxe2+ Kxe2 b4 Qh5 Kg7 Ng4 Rh8 Nf6 Qd8 Qg4+ Kf8 Ke1 c6 b3 Qd3 Qg3 Qxg3+ hxg3 Bb5 Rd1 h5 Rd7 a5 Ra7 Kg7 Kf2 h4 gxh4 Rxh4 Kg3 Rh1 Rxa5 Rg1+ Kf3 Rf1+ Kg2 Rc1 Ra7 Kg6 Ra8 Rc2+ Kg3 Rc1 Kf2 Rc3 f5+ Kg5 fxe6 fxe6 Re8 Rc2+ Kg3 Rxa2 Rxe6 Rb2 Nh7+ Kh5 Nf6+ Kg5 Nh7+ Kh5 Nf6+ Kg5",
               [42, 0, 28, 5, 8, 50, 7, 10, -19, 16, -21, 20, 4, 11, -3, 9, 24, 24, 18, 37, 24, 40, 30, 41, 37, 37, 43, 43, 49, 64, 24, 38, 41, 17, 39, 44, 22, 49, 39, 20, 9, 9, 36, -8, -6, -5, -5, 3, -22, 0, 10, 5, 35, 35, 6, 5, 13, 110, 105, 119, 118, 124, 125, 118, 110, 116, 110, 33, 29, 63, 58, 58, 58, 61, 76, 53, 44, 56, 32, 45, 45, 38, 57, 56, 58, 60, 51, 73, 64, 62, 60, 55, 53, 60, 56, 64, 55, 53, 58, 23, 23, 0, 0, 0, 0, 0, 0, 0, 0, 34, 0, 0, 0, 0, 0, 0, 0],
               [71: .best]),
        sample("5A1E0001-0000-4000-8000-000000000003", "2026-12-18", "Kaito Brandt", "Selma Quill", "Night Rapid (demo)",
               "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6 Bg5 e5 Nf5 Bxf5 exf5 h6 Bxf6 Qxf6 Qh5 Nd7 Nd5 Qd8 O-O-O Be7 Bc4 Rc8 Nf6+ Nxf6 Qxf7+ Kd7 Rxd6+ Kxd6 Rd1+ Kc7 Rxd8 Kxd8 b3 b5 Qxg7 Rh7 Qg3 bxc4 Qxe5 Rg7 Qa5+ Rc7 Qxa6 Rg5 Qa8+ Rc8 Qf3 c3 h4 Rg4 g3 Re4 Qd1+ Kc7 Kb1 Rd8 Qc1 Red4 a4 Rd1 f3 Rxc1+ Kxc1 Nd5 h5 Nb4 a5 Bc5 f6 Be3+ Kb1 Rd1#",
               [42, -8, 49, 42, 58, 30, 28, 38, 38, 39, 52, 63, 24, 22, 22, 20, 23, 39, 46, 33, 48, 46, 48, 43, 40, 26, 103, 77, 110, 110, 110, -26, 84, 84, 135, 102, 127, -70, -60, -186, -194, -194, -188, -193, -153, -152, -157, -151, -158, -162, -164, -169, -172, -185, -199, -244, -252, -287, -290, -331, -304, -702, -725, -763, -765, -817, -805, -800, -827, -29993, -29994, -29995, -29996, -29997, -29998, -29999, -30000],
               [21: .best, 26: .brilliant, 30: .mistake, 32: .best, 36: .mistake, 38: .mistake, 39: .best, 60: .blunder, 61: .best, 63: .best, 68: .blunder]),
        sample("5A1E0001-0000-4000-8000-000000000004", "2026-12-15", "Odette Farrow", "Bram Castellan", "Lantern Cup (demo)",
               "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Nc3 b5 Bb3 b4 Nd5 Nxe4 Re1 f5 d3 Nf6 Nxe5 Nxe5 Rxe5 Nxd5 Bxd5 c6 Bg5 cxd5 Bxe7 Qxe7 Qh5+ g6 Rxe7+ Kxe7 Qh4+ Kf7 Re1 Bb7 Re7+ Kg8 Qf6 Rf8 Qg7#",
               [42, -8, 20, 44, 44, 26, -5, -24, -12, 5, -16, 14, 31, 31, 6, 97, 97, 104, 141, 172, 152, 242, 242, 293, 293, 393, 393, 387, 385, 438, 438, 472, 472, 474, 474, 483, 483, 966, 29995, 29996, 29997, 29998, 29999, 30000],
               [12: .best, 26: .brilliant, 35: .best, 37: .blunder]),
        sample("5A1E0001-0000-4000-8000-000000000005", "2026-12-12", "Juno Aldermoor", "Pax Lindqvist", "Harbour Open (demo)",
               "e4 e6 d4 d5 Nc3 Nf6 e5 Nfd7 Nf3 Be7 a3 c6 Bf4 O-O Bd3 c5 O-O c4 Be2 Nc6 b3 f6 Qd2 fxe5 dxe5 g5 Bxg5 Bxg5 Nxg5 Ndxe5 f4 Ng6 f5 Nf4 Rxf4 cxb3 fxe6 b2 Rb1 h6 Rxf8+ Qxf8 Rxb2 hxg5 Qxg5+ Qg7 Qxd5 Qd4+ Qxd4 Nxd4 Bc4 Bxe6 Bxe6+ Nxe6 Rxb7 Rc8 Nd5 Rxc2 Rxa7 Rd2 Nf6+ Kf8 g4 Nd4 Nh7+ Ke8 Ng5 Re2 h4 Re1+ Kf2 Re2+ Kg3 Nc6 Ra8+ Ke7 h5 Kf6 Nf3 Re3 g5+ Ke7 h6 Ne5 h7 Rxf3+ Kg2 Nf7 g6 Rc3 gxf7 Rc2+ Kf3 Rc3+ Ke2 Rc2+ Kd3 Kxf7 Kxc2 Ke6 h8=Q Kf5 a4 Ke6 a5 Kd5 a6 Kc5 Qe5+ Kb6 Qd6+ Ka5 Rb8 Ka4 Qb4#",
               [42, -8, 35, 27, 24, 27, 49, 26, 69, 84, 61, 33, 70, 77, 61, 56, 52, 42, 58, 68, 66, 78, 66, 68, 68, 67, 111, 123, 97, 97, 97, 114, 113, 129, 349, 353, 353, 358, 191, 377, 352, 384, 384, 321, 321, 360, 353, 300, 279, 269, 282, 292, 281, 287, 287, 285, 294, 294, 290, 305, 296, 282, 249, 275, 275, 285, 279, 284, 297, 304, 320, 317, 317, 308, 349, 397, 363, 408, 415, 415, 445, 454, 677, 697, 711, 722, 722, 1008, 1064, 1088, 1129, 1133, 1136, 1136, 1572, 1553, 1623, 1634, 1665, 1665, 1665, 1719, 1677, 1724, 1828, 1882, 1906, 29990, 2592, 29992, 29995, 29996, 29997, 29998, 29999, 30000],
               [18: .best, 33: .mistake, 61: .best, 81: .mistake, 82: .best, 86: .best, 93: .blunder]),
        sample("5A1E0001-0000-4000-8000-000000000006", "2026-12-09", "Wren Castile", "Ilse Varga", "Night Rapid (demo)",
               "d4 d5 Bf4 Nf6 e3 c5 c3 Nc6 Nd2 Bf5 Ngf3 Qb6 Qb3 c4 Qxb6 axb6 a4 b5 a5 Rxa5 Rxa5 Nxa5 Nh4 Bd3 Bxd3 cxd3 Be5 Ng4 Nhf3 Nc4 Bf4 Nxb2 O-O Nc4 Ra1 Nf6 Ra8+ Kd7 Ra7 Kc6 Nxc4 dxc4 Ne5+ Kb6 Ra1 Ne4 Nd7+ Kc6 Ne5+ Kd5 Nxf7 Rg8 Rc1 g5 Be5 Nxc3 e4+ Kxe4 Re1+ Kd5 Rf1 d2 f3 Bg7 Bxg7 Rxg7 Nh6 d1=Q Rxd1 Nxd1 Kf1 c3 Ke2 Nb2 Nf5 Rf7 Ne3+ Kxd4 Nc2+ Kc5 Ne3 b4 Nc2 b3 Na1 Kb4 h4 gxh4 f4 c2 Nxc2+ bxc2 Kd2 Kb3 g3 h3 g4 Nc4+ Ke2 c1=Q f5 Qe3+ Kd1 Nb2#",
               [42, 0, 28, 20, 18, 22, -9, 2, -3, 0, -23, -20, -25, -6, 4, -8, -8, -43, -51, -47, -60, -56, -47, -74, -74, -116, -116, -134, -123, -149, -131, -146, -134, -134, -125, -141, -130, -108, -145, -153, -155, -199, -199, -163, -163, -238, -238, -263, -263, -235, -235, -265, -265, -248, -391, -393, -500, -500, -500, -622, -622, -655, -655, -742, -713, -718, -793, -753, -955, -968, -1035, -925, -899, -899, -933, -933, -966, -973, -965, -978, -991, -1105, -1165, -1199, -1199, -1249, -1334, -1399, -1689, -1528, -2068, -2068, -2310, -2310, -2389, -2876, -2981, -29993, -29994, -29995, -29996, -29997, -29998, -29999, -30000],
               [49: .best, 55: .brilliant, 58: .mistake, 72: .best])
    ]

    private static func sample(_ id: String, _ day: String, _ white: String, _ black: String, _ event: String,
                               _ moves: String, _ scores: [Int], _ marks: [Int: MoveMark]) -> ArchivedGame {
        var game = Game()
        for san in moves.split(separator: " ") { game.play(san: String(san)) }
        let date = (try? Date(day + "T12:00:00Z", strategy: .iso8601)) ?? Date(timeIntervalSince1970: 0)
        return ArchivedGame(id: UUID(uuidString: id) ?? UUID(), date: date, title: white + " – " + black, game: game, white: white, black: black,
                            event: event, analysis: GameAnalysis(scores: scores, marks: marks), isSample: true)
    }
}
