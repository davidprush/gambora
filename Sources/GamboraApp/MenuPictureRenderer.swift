import AppKit

/// Offscreen pictures of the real menu bar. AppKit builds the menus from the app's Commands;
/// this draws those NSMenu items (titles, shortcuts, enabled and checked state, submenus)
/// into bitmaps. No menu is opened on screen and no window is ordered front.
enum MenuPictureRenderer {
    struct Row {
        var title: String
        var shortcut: String
        var enabled: Bool
        var checked: Bool
        var submenu: Bool
        var separator: Bool
    }

    static func renderAll(_ main: NSMenu, to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tops = main.items
        for item in tops {
            let slug = item.title.lowercased().replacingOccurrences(of: " ", with: "-")
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let image = draw(main: main, open: item, appearance: NSAppearance(named: appearance)!)
                let url = folder.appendingPathComponent("g151-menu-\(slug)-\(name).png")
                if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: url)
                }
            }
        }
    }

    static func rows(_ menu: NSMenu) -> [Row] {
        menu.items.filter { !$0.isHidden }.map { item in
            Row(title: item.title,
                shortcut: shortcutText(item),
                enabled: item.isEnabled || item.submenu != nil,
                checked: item.state == .on,
                submenu: item.submenu != nil,
                separator: item.isSeparatorItem)
        }
    }

    static func shortcutText(_ item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        let f = item.keyEquivalentModifierMask
        var text = ""
        if f.contains(.control) { text += "⌃" }
        if f.contains(.option) { text += "⌥" }
        if f.contains(.shift) { text += "⇧" }
        if f.contains(.command) { text += "⌘" }
        let key = item.keyEquivalent
        let scalar = key.unicodeScalars.first!.value
        switch Int(scalar) {
        case NSRightArrowFunctionKey: text += "→"
        case NSLeftArrowFunctionKey: text += "←"
        case NSUpArrowFunctionKey: text += "↑"
        case NSDownArrowFunctionKey: text += "↓"
        default:
            if key == " " { text += "Space" } else { text += key.uppercased() }
        }
        return text
    }

    static func draw(main: NSMenu, open: NSMenuItem, appearance: NSAppearance) -> NSImage {
        var result = NSImage(size: NSSize(width: 10, height: 10))
        appearance.performAsCurrentDrawingAppearance {
            result = drawNow(main: main, open: open, dark: appearance.name == .darkAqua)
        }
        return result
    }

    static func menuWidth(_ rows: [Row], font: NSFont) -> CGFloat {
        var width: CGFloat = 180
        for row in rows where !row.separator {
            let title = (row.title as NSString).size(withAttributes: [.font: font]).width
            let key = (row.shortcut as NSString).size(withAttributes: [.font: font]).width
            width = max(width, 34 + title + (key > 0 ? key + 36 : 0) + (row.submenu ? 28 : 18))
        }
        return ceil(width)
    }

    static func drawNow(main: NSMenu, open: NSMenuItem, dark: Bool) -> NSImage {
        let scale: CGFloat = 2
        let font = NSFont.menuFont(ofSize: 13)
        let barFont = NSFont.menuBarFont(ofSize: 13)
        let barHeight: CGFloat = 30
        let rowHeight: CGFloat = 24
        let sepHeight: CGFloat = 11
        let pad: CGFloat = 6

        let openRows = rows(open.submenu ?? NSMenu())
        let openWidth = menuWidth(openRows, font: font)
        func height(_ rows: [Row]) -> CGFloat {
            rows.reduce(pad * 2) { $0 + ($1.separator ? sepHeight : rowHeight) }
        }
        let openHeight = height(openRows)

        // Cascade the first level of submenus beside the open menu.
        var cascades: [(title: String, rows: [Row], y: CGFloat)] = []
        var cursor = pad
        var rowTops: [CGFloat] = []
        for row in openRows {
            rowTops.append(cursor)
            cursor += row.separator ? sepHeight : rowHeight
        }
        if let submenu = open.submenu {
            for (index, item) in submenu.items.enumerated() where item.submenu != nil && !item.isSeparatorItem && item.title != "Services" && !(item.submenu?.items.isEmpty ?? true) {
                cascades.append((item.title, rows(item.submenu!), rowTops[index]))
            }
        }

        let barTitles = main.items.map(\.title)
        var barWidth: CGFloat = 16
        var titleX: [CGFloat] = []
        // Apple menu placeholder plus titles.
        barWidth += 28
        for title in barTitles {
            titleX.append(barWidth)
            let bold = title == barTitles.first
            let f = bold ? NSFont.boldSystemFont(ofSize: 13) : barFont
            barWidth += (title as NSString).size(withAttributes: [.font: f]).width + 22
        }
        barWidth += 8

        var cascadeWidth: CGFloat = 0
        var cascadeHeight: CGFloat = 0
        for cascade in cascades {
            cascadeWidth = max(cascadeWidth, menuWidth(cascade.rows, font: font))
            cascadeHeight += height(cascade.rows) + 8
        }
        let openIndex = main.items.firstIndex(of: open) ?? 0
        let menuX = max(8, titleX[openIndex] - 8)
        let contentWidth = max(barWidth, menuX + openWidth + (cascades.isEmpty ? 0 : cascadeWidth + 6) + 16)
        let cascadeShift = cascades.map { max(0, $0.y - pad) }.max() ?? 0
        let contentHeight = barHeight + 8 + max(openHeight, cascadeHeight + cascadeShift) + 24

        let pixelsWide = Int(contentWidth * scale)
        let pixelsHigh = Int(contentHeight * scale)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: contentWidth, height: contentHeight)
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: 1, y: 1)

        let background = dark ? NSColor(calibratedWhite: 0.12, alpha: 1) : NSColor(calibratedWhite: 0.93, alpha: 1)
        background.setFill()
        NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight).fill()

        // Menu bar
        let barRect = NSRect(x: 0, y: contentHeight - barHeight, width: contentWidth, height: barHeight)
        (dark ? NSColor(calibratedWhite: 0.18, alpha: 0.98) : NSColor(calibratedWhite: 0.98, alpha: 0.98)).setFill()
        barRect.fill()
        let barText = dark ? NSColor.white : NSColor.black
        ("●" as NSString).draw(at: NSPoint(x: 14, y: contentHeight - barHeight + 7), withAttributes: [.font: barFont, .foregroundColor: barText])
        for (index, title) in barTitles.enumerated() {
            let bold = index == 0
            let f = bold ? NSFont.boldSystemFont(ofSize: 13) : barFont
            let size = (title as NSString).size(withAttributes: [.font: f])
            let x = titleX[index]
            if main.items[index] === open {
                let highlight = NSRect(x: x - 8, y: contentHeight - barHeight + 3, width: size.width + 16, height: barHeight - 6)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: highlight, xRadius: 5, yRadius: 5).fill()
                (title as NSString).draw(at: NSPoint(x: x, y: contentHeight - barHeight + 7), withAttributes: [.font: f, .foregroundColor: NSColor.white])
            } else {
                (title as NSString).draw(at: NSPoint(x: x, y: contentHeight - barHeight + 7), withAttributes: [.font: f, .foregroundColor: barText])
            }
        }

        let menuTop = contentHeight - barHeight - 6
        drawMenu(openRows, font: font, x: menuX, top: menuTop, width: openWidth, dark: dark, rowHeight: rowHeight, sepHeight: sepHeight, pad: pad)
        if !cascades.isEmpty {
            let cx = menuX + openWidth + 4
            var nextTop = menuTop
            for cascade in cascades {
                let top = min(menuTop - cascade.y + pad, nextTop)
                let h = height(cascade.rows)
                drawMenu(cascade.rows, font: font, x: cx, top: top, width: menuWidth(cascade.rows, font: font), dark: dark, rowHeight: rowHeight, sepHeight: sepHeight, pad: pad)
                nextTop = top - h - 8
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: contentWidth, height: contentHeight))
        image.addRepresentation(rep)
        return image
    }

    static func drawMenu(_ rows: [Row], font: NSFont, x: CGFloat, top: CGFloat, width: CGFloat, dark: Bool,
                         rowHeight: CGFloat, sepHeight: CGFloat, pad: CGFloat) {
        let h = rows.reduce(pad * 2) { $0 + ($1.separator ? sepHeight : rowHeight) }
        let rect = NSRect(x: x, y: top - h, width: width, height: h)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.22)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        (dark ? NSColor(calibratedWhite: 0.22, alpha: 0.98) : NSColor(calibratedWhite: 0.99, alpha: 0.98)).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
        NSGraphicsContext.restoreGraphicsState()

        let text = dark ? NSColor.white : NSColor.black
        let dim = dark ? NSColor(calibratedWhite: 1, alpha: 0.38) : NSColor(calibratedWhite: 0, alpha: 0.35)
        var y = top - pad
        for row in rows {
            if row.separator {
                y -= sepHeight
                (dark ? NSColor(calibratedWhite: 1, alpha: 0.16) : NSColor(calibratedWhite: 0, alpha: 0.14)).setFill()
                NSRect(x: x + 12, y: y + sepHeight / 2, width: width - 24, height: 1).fill()
                continue
            }
            y -= rowHeight
            let color = row.enabled ? text : dim
            let baseline = y + 5
            if row.checked {
                ("✓" as NSString).draw(at: NSPoint(x: x + 10, y: baseline), withAttributes: [.font: font, .foregroundColor: color])
            }
            (row.title as NSString).draw(at: NSPoint(x: x + 28, y: baseline), withAttributes: [.font: font, .foregroundColor: color])
            if !row.shortcut.isEmpty {
                let size = (row.shortcut as NSString).size(withAttributes: [.font: font])
                (row.shortcut as NSString).draw(at: NSPoint(x: x + width - size.width - (row.submenu ? 26 : 14), y: baseline),
                                                withAttributes: [.font: font, .foregroundColor: color])
            }
            if row.submenu {
                ("›" as NSString).draw(at: NSPoint(x: x + width - 16, y: baseline), withAttributes: [.font: font, .foregroundColor: color])
            }
        }
    }
}
