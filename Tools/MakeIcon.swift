// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Generates all icon assets:
// - the app iconset and .icns from the exported Default rendition of the
//   adaptive source (Resources/Brand/AppIcon-Default.png)
// - the menu bar template glyph and BrandMark from the wordmark master
//   (Resources/Brand/logo.png)
// AppIcon-Default.png is a hand-exported twin of Resources/Brand/AppIcon.icon;
// re-export it whenever the Icon Composer project changes. The build cannot read
// .icon bundles directly: actool exists only inside full Xcode 26, and the
// supported local floor is Command Line Tools alone.
// Usage: swift MakeIcon.swift <output_dir> [--dev]
import AppKit

// Current macOS misreads PNG payloads in the legacy small chunks. It downsamples
// ic07 for 1x and uses the explicit ic11/ic12 representations on Retina displays.
let iconSizes: [(name: String, px: Int, icnsType: String?)] = [
    ("icon_16x16", 16, nil), ("icon_16x16@2x", 32, "ic11"),
    ("icon_32x32", 32, nil), ("icon_32x32@2x", 64, "ic12"),
    ("icon_128x128", 128, "ic07"), ("icon_128x128@2x", 256, "ic13"),
    ("icon_256x256", 256, "ic08"), ("icon_256x256@2x", 512, "ic14"),
    ("icon_512x512", 512, "ic09"), ("icon_512x512@2x", 1024, "ic10"),
]

let args = CommandLine.arguments
let outDir = args.count > 1 ? args[1] : "AppIcon.iconset"
let isDev = args.contains("--dev")
let scriptDir = URL(fileURLWithPath: args[0]).deletingLastPathComponent()
let projectDir = scriptDir.deletingLastPathComponent()
let logoPath = projectDir.appendingPathComponent("Resources/Brand/logo.png").path

guard let logo = NSImage(contentsOfFile: logoPath),
      let logoTIFF = logo.tiffRepresentation,
      let logoRep = NSBitmapImageRep(data: logoTIFF)
else {
    print("could not load \(logoPath)")
    exit(1)
}

let appIconPath = projectDir.appendingPathComponent("Resources/Brand/AppIcon-Default.png").path
guard let appIconMaster = NSImage(contentsOfFile: appIconPath) else {
    print("could not load \(appIconPath)")
    exit(1)
}

/// Bounding box of visible (non-transparent) pixels, so the mark can be
/// centered optically regardless of padding in the source file.
func contentBounds(of rep: NSBitmapImageRep) -> CGRect {
    var minX = rep.pixelsWide, minY = rep.pixelsHigh, maxX = 0, maxY = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.05 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
    }
    guard maxX > minX, maxY > minY else {
        return CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
    }
    return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
}

let bounds = contentBounds(of: logoRep)
// NSImage draws bottom-up while colorAt() is top-down — flip Y for drawing.
let sourceRect = CGRect(x: bounds.minX,
                        y: CGFloat(logoRep.pixelsHigh) - bounds.maxY,
                        width: bounds.width,
                        height: bounds.height)

func bitmapCanvas(_ px: Int, _ py: Int) -> NSBitmapImageRep? {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: py,
                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                     isPlanar: false, colorSpaceName: .deviceRGB,
                     bytesPerRow: 0, bitsPerPixel: 0)
}

/// Draws the trimmed mark fitted into `target`, preserving aspect ratio.
func drawMark(into target: CGRect) {
    let scale = min(target.width / sourceRect.width, target.height / sourceRect.height)
    let size = CGSize(width: sourceRect.width * scale, height: sourceRect.height * scale)
    let rect = CGRect(x: target.midX - size.width / 2,
                      y: target.midY - size.height / 2,
                      width: size.width, height: size.height)
    logo.draw(in: rect, from: sourceRect, operation: .sourceOver, fraction: 1,
              respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high.rawValue])
}

// MARK: - App icon

func renderAppIcon(px: Int, isDev: Bool) -> Data? {
    let size = CGFloat(px)
    guard let rep = bitmapCanvas(px, px), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    rep.size = NSSize(width: size, height: size)

    // Every renderer in MakeIcon.swift focuses the graphics context before
    // drawing; without this the draws land nowhere and the PNGs come out empty.
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    
    // Draw the base app icon
    appIconMaster.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
                       from: NSRect(origin: .zero, size: appIconMaster.size),
                       operation: .sourceOver, fraction: 1,
                       respectFlipped: false,
                       hints: [.interpolation: NSImageInterpolation.high.rawValue])
    
    // For dev builds, add a red tint and a simple "DEV" badge
    if isDev {
        // Apply a red tint by drawing a semi-transparent red overlay
        let redOverlay = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.3)
        let path = NSBezierPath(rect: NSRect(x: 0, y: 0, width: size, height: size))
        redOverlay.setFill()
        path.fill()
        
        // Draw a LARGE, prominent red badge with "DEV" text in top-right ON TOP of red overlay
        // Badge size should be proportional to icon size (about 1/3 of the icon)
        let badgeSize = min(max(12, size / 3), size - 8)
        let padding = max(4, size / 16)
        let badgeRect = NSRect(
            x: size - badgeSize - padding,
            y: size - badgeSize - padding,
            width: badgeSize,
            height: badgeSize
        )
        
        print("DEBUG: Drawing DEV badge at: \(badgeRect), size: \(size)")
        
        // Use sourceOver compositing for badge to ensure it's on top of red overlay
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        
        // Draw red badge background by directly manipulating pixels
        let badgeRed = NSColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
        let badgeWhite = NSColor.white
        let badgeBlack = NSColor.black
        
        // Fill badge background with red
        for y in Int(badgeRect.minY)..<Int(badgeRect.maxY) {
            for x in Int(badgeRect.minX)..<Int(badgeRect.maxX) {
                // Check if point is inside rounded rect
                let dx = CGFloat(x) - badgeRect.midX
                let dy = CGFloat(y) - badgeRect.midY
                let rx = badgeSize / 2
                let ry = badgeSize / 2
                let cornerRadius = max(2, badgeSize / 8)
                // Simple check: if near corners, check if inside rounded corner
                let inCorner = (abs(dx) > rx - cornerRadius && abs(dy) > ry - cornerRadius)
                if !inCorner || (dx*dx)/(rx*rx) + (dy*dy)/(ry*ry) <= 1 {
                    rep.setColor(badgeRed, atX: x, y: y)
                }
            }
        }
        
        // Draw "DEV" text in white on the badge using direct pixel manipulation
        let badgeText = "DEV" as NSString
        let fontSize = max(8, badgeSize / 2)
        let font = NSFont.boldSystemFont(ofSize: fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .strokeColor: NSColor.black,
            .strokeWidth: -1.5
        ]
        let textSize = badgeText.size(withAttributes: attributes)
        let textRect = NSRect(
            x: badgeRect.midX - textSize.width / 2,
            y: badgeRect.midY - textSize.height / 2,
            width: textSize.width,
            height: textSize.height
        )
        
        // Draw text by rendering to a temporary image and copying pixels
        let textImage = NSImage(size: NSSize(width: textSize.width, height: textSize.height))
        textImage.lockFocus()
        badgeText.draw(in: NSRect(origin: .zero, size: textSize), withAttributes: attributes)
        textImage.unlockFocus()
        
        if let textRep = textImage.tiffRepresentation,
           let textBitmap = NSBitmapImageRep(data: textRep) {
            for y in 0..<textBitmap.pixelsHigh {
                for x in 0..<textBitmap.pixelsWide {
                    let color = textBitmap.colorAt(x: x, y: y)
                    if let c = color, c.alphaComponent > 0.1 {
                        let destX = Int(textRect.minX) + x
                        let destY = Int(textRect.minY) + y
                        if destX >= 0 && destX < px && destY >= 0 && destY < px {
                            rep.setColor(c, atX: destX, y: destY)
                        }
                    }
                }
            }
        }
    }
    
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

// MARK: - Menu bar glyph (template)

// The mark is ~1.97:1, so fitting it into a fixed box made the width the
// limiting side and left the height unused, rendering it far shorter than the
// menu bar icons around it. Size from the height and let the width follow.
let menuBarGlyphHeight: CGFloat = 12.5
// Centered geometrically the mark reads high, since the thin ring tails carry
// the bounding box below the planet body. Drop it onto the same visual floor
// as its neighbours.
let menuBarGlyphDrop: CGFloat = 1
// Taller than the mark needs: the same canvas holds the compact Keep Awake
// symbols. Keep in sync with BlackHoleGlyph.pointSize in
// Sources/Vorssaint/App/StatusItemController.swift; `--selftest` enforces it.
let menuBarCanvas = (width: 26, height: 20)

func renderMenuBarIcon(scale: Int, isDev: Bool) -> Data? {
    let width = menuBarCanvas.width * scale, height = menuBarCanvas.height * scale
    guard let rep = bitmapCanvas(width, height), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    rep.size = NSSize(width: menuBarCanvas.width, height: menuBarCanvas.height)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    // Height-limited target spanning the full canvas width: drawMark keeps the
    // aspect ratio and centers, landing the mark at 24.6×12.5 pt. Coordinates
    // are bottom-up, so dropping it lowers y.
    let ink = menuBarGlyphHeight * CGFloat(scale)
    let y = (CGFloat(height) - ink) / 2 - menuBarGlyphDrop * CGFloat(scale)
    drawMark(into: CGRect(x: 0, y: y, width: CGFloat(width), height: ink))
    
    // For dev builds, add a small red indicator dot in top-right
    if isDev {
        let dotSize = max(3, scale * 2)
        // Top-right in BOTTOM-UP coordinates
        let dotRect = NSRect(x: CGFloat(width) - CGFloat(dotSize) - 2, y: CGFloat(height) - CGFloat(dotSize) - 2, width: CGFloat(dotSize), height: CGFloat(dotSize))
        let redColor = NSColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0)
        let dotPath = NSBezierPath(ovalIn: dotRect)
        redColor.setFill()
        dotPath.fill()
    }
    
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func appendFourCC(_ value: String, to data: inout Data) {
    data.append(contentsOf: value.utf8)
}

func appendUInt32BE(_ value: Int, to data: inout Data) {
    let clamped = UInt32(value)
    data.append(UInt8((clamped >> 24) & 0xff))
    data.append(UInt8((clamped >> 16) & 0xff))
    data.append(UInt8((clamped >> 8) & 0xff))
    data.append(UInt8(clamped & 0xff))
}

func writeICNS(entries: [(type: String, data: Data)], to url: URL) throws {
    let totalLength = 8 + entries.reduce(0) { $0 + 8 + $1.data.count }
    var icns = Data()
    appendFourCC("icns", to: &icns)
    appendUInt32BE(totalLength, to: &icns)
    for entry in entries {
        appendFourCC(entry.type, to: &icns)
        appendUInt32BE(8 + entry.data.count, to: &icns)
        icns.append(entry.data)
    }
    try icns.write(to: url)
}

try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
var icnsEntries: [(type: String, data: Data)] = []
for (name, px, icnsType) in iconSizes {
    guard let data = renderAppIcon(px: px, isDev: isDev) else {
        print("failed to render \(name)")
        exit(1)
    }
    try data.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    if let icnsType {
        icnsEntries.append((type: icnsType, data: data))
    }
}
try writeICNS(entries: icnsEntries, to: URL(fileURLWithPath: "\(outDir)/../AppIcon.icns"))

for scale in [1, 2] {
    guard let data = renderMenuBarIcon(scale: scale, isDev: isDev) else {
        print("failed to render menu bar icon @\(scale)x")
        exit(1)
    }
    let suffix = scale == 1 ? "" : "@2x"
    try data.write(to: URL(fileURLWithPath: "\(outDir)/../MenuBarIcon\(suffix).png"))
}

// Trimmed mark for in-app use (panel header, onboarding, About).
let markWidth = 640
let markHeight = Int(CGFloat(markWidth) * sourceRect.height / sourceRect.width)
if let rep = bitmapCanvas(markWidth, markHeight), let ctx = NSGraphicsContext(bitmapImageRep: rep) {
    rep.size = NSSize(width: markWidth, height: markHeight)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    drawMark(into: CGRect(x: 0, y: 0, width: CGFloat(markWidth), height: CGFloat(markHeight)))
    NSGraphicsContext.restoreGraphicsState()
    if let data = rep.representation(using: .png, properties: [:]) {
        try data.write(to: URL(fileURLWithPath: "\(outDir)/../BrandMark.png"))
    }
}
print("iconset written to \(outDir)\(isDev ? " (dev)" : "")")
