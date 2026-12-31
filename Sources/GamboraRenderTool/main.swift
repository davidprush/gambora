import AppKit
import Foundation

// Developer tool. Usage:
//   GamboraRenderTool renders <folder>   window and board pictures for review
//   GamboraRenderTool new <folder>       only the pictures added in version 1.1
//   GamboraRenderTool hud <folder>       only the pictures added in version 1.2
//   GamboraRenderTool rules <folder>     only the pictures added in version 1.3
//   GamboraRenderTool icon <folder>      app icon at every size, as an iconset
//   GamboraRenderTool samples <file>     rebuilds Sources/GamboraReplay/SampleGames.swift
let arguments = CommandLine.arguments
if arguments.count == 2 && arguments[1] == "bench" { try MainActor.assumeIsolated { try V140Pictures.runBench() }; exit(0) }
guard arguments.count == 3 else {
    print("usage: GamboraRenderTool renders|new|hud|rules|icon|samples <path>")
    exit(2)
}
let target = URL(fileURLWithPath: arguments[2])

func savePNG(_ rep: NSBitmapImageRep, _ url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url)
}

switch arguments[1] {
case "samples": try SampleMaker.run(target)
case "icon": try IconMaker.run(target)
case "new": try MainActor.assumeIsolated { try WindowPictures.runNew(target) }
case "hud": try MainActor.assumeIsolated { try WindowPictures.runHUD(target) }
case "rules": try MainActor.assumeIsolated { try WindowPictures.runRules(target) }
case "v140": try MainActor.assumeIsolated { try V140Pictures.run(target) }
case "v150": try MainActor.assumeIsolated { try V150Pictures.run(target) }
case "v140gold": try MainActor.assumeIsolated { try GoldMatchPictures.run(target) }
case "renders": try MainActor.assumeIsolated { try WindowPictures.run(target) }
default:
    print("unknown command")
    exit(2)
}
