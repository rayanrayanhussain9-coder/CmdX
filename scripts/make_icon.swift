import Cocoa

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)

    // Deep indigo-to-charcoal background gradient
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.34, alpha: 1.0),
        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.16, alpha: 1.0)
    ])
    gradient?.draw(in: squircle, angle: -90)

    // Subtle inner highlight border
    NSColor.white.withAlphaComponent(0.16).setStroke()
    squircle.lineWidth = max(1.0, s * 0.015)
    squircle.stroke()

    // Scissors SF Symbol in crisp white
    if let symbol = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.38, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let configured = symbol.withSymbolConfiguration(cfg) {
            let symSize = configured.size
            let targetW = s * 0.48
            let scale = targetW / max(symSize.width, symSize.height, 1)
            let drawW = symSize.width * scale
            let drawH = symSize.height * scale
            let drawRect = NSRect(
                x: (s - drawW) / 2.0,
                y: (s - drawH) / 2.0 + s * 0.07,
                width: drawW,
                height: drawH
            )
            configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
    }

    // Crisp "⌘X" label at bottom when size >= 32
    if pixelSize >= 32 {
        let font = NSFont.systemFont(ofSize: s * 0.16, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedRed: 0.56, green: 0.78, blue: 1.0, alpha: 0.96)
        ]
        let label = NSAttributedString(string: "⌘X", attributes: attrs)
        let lSize = label.size()
        label.draw(at: NSPoint(x: (s - lSize.width) / 2.0, y: rect.minY + s * 0.085))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (filename, size) in specs {
    if let data = renderIcon(pixelSize: size) {
        try data.write(to: iconsetURL.appendingPathComponent(filename))
    }
}
