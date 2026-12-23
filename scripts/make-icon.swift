// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

// Draws the Local Whisper logo and writes it everywhere it is used, from one set of measures:
//   swiftc -parse-as-library scripts/make-icon.swift -o /tmp/make-icon && /tmp/make-icon . /tmp/icon
// Phone icons, the website icon, and the logo with the name go straight into the repository. The Mac icon is
// written to /tmp/icon/AppIcon.icon for actool (Xcode):
//   cd /tmp/icon && mkdir -p out && xcrun actool "$PWD/AppIcon.icon" --compile "$PWD/out" --app-icon AppIcon \
//     --include-all-app-icons --output-partial-info-plist "$PWD/out/icon.plist" --platform macosx --target-device mac \
//     --minimum-deployment-target 26.0 --development-region en --enable-on-demand-resources NO
// Its results live in LocalWhisperUI/Resources/Assets.car and src/whisper_voice/assets/LocalWhisper.icns, so building
// the app needs no Xcode. VoiceMark and MenuBarMark in VoiceView.swift draw the same logo in the app.
import AppKit

/// Your voice on both sides, and in the middle the text cursor it becomes. On a 100 grid around its center.
enum Logo {
    static let bars: [(offset: CGFloat, height: CGFloat)] = [(19.2, 33), (35.2, 16.5)]
    static let barWidth: CGFloat = 10.4
    static let height: CGFloat = 68, stem: CGFloat = 10.6, arm: CGFloat = 13, thickness: CGFloat = 7.8, dip: CGFloat = 4

    static let ink = "1B262C", ice = "BBE1FA", paper = "EBF6FE"
    /// One step brighter than the accent #3282B8, which gets lost on ink at small sizes.
    static let lit = "459FDC", accent = "3282B8"

    static func color(_ hex: String) -> CGColor {
        let value = UInt32(hex, radix: 16) ?? 0
        return CGColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    static func drawBars(in context: CGContext, _ hex: String) {
        context.setFillColor(color(hex))
        for bar in bars {
            for side in [-1.0, 1.0] as [CGFloat] {
                let rect = CGRect(x: side * bar.offset - barWidth / 2, y: -bar.height / 2, width: barWidth, height: bar.height)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
            }
        }
        context.fillPath()
    }

    static func drawCursor(in context: CGContext, _ hex: String) {
        context.setFillColor(color(hex))
        context.setStrokeColor(color(hex))
        let body = CGRect(x: -stem / 2, y: -height / 2 + dip, width: stem, height: height - dip * 2)
        context.addPath(CGPath(roundedRect: body, cornerWidth: stem / 2, cornerHeight: stem / 2, transform: nil))
        context.fillPath()
        context.setLineWidth(thickness)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for end in [-1.0, 1.0] as [CGFloat] {
            let y = end * (height / 2 - thickness / 2)
            for side in [-1.0, 1.0] as [CGFloat] {
                context.move(to: CGPoint(x: 0, y: y - end * dip))
                context.addCurve(to: CGPoint(x: side * arm, y: y), control1: CGPoint(x: side * arm * 0.18, y: y - end * dip * 0.15), control2: CGPoint(x: side * arm * 0.5, y: y))
            }
        }
        context.strokePath()
    }

    /// The same shapes for SVG, y down.
    static func svg(bars barHex: String, cursor cursorHex: String) -> String {
        var out = "<g fill=\"#\(barHex)\">"
        for bar in bars {
            for side in [-1.0, 1.0] as [CGFloat] {
                out += "<rect x=\"\(f(side * bar.offset - barWidth / 2))\" y=\"\(f(-bar.height / 2))\" width=\"\(f(barWidth))\" height=\"\(f(bar.height))\" rx=\"\(f(barWidth / 2))\"/>"
            }
        }
        out += "</g><rect x=\"\(f(-stem / 2))\" y=\"\(f(-height / 2 + dip))\" width=\"\(f(stem))\" height=\"\(f(height - dip * 2))\" rx=\"\(f(stem / 2))\" fill=\"#\(cursorHex)\"/><path d=\""
        for end in [-1.0, 1.0] as [CGFloat] {
            let y = end * (height / 2 - thickness / 2)
            for side in [-1.0, 1.0] as [CGFloat] {
                out += "M0 \(f(y - end * dip))C\(f(side * arm * 0.18)) \(f(y - end * dip * 0.15)) \(f(side * arm * 0.5)) \(f(y)) \(f(side * arm)) \(f(y))"
            }
        }
        return out + "\" fill=\"none\" stroke=\"#\(cursorHex)\" stroke-width=\"\(f(thickness))\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/>"
    }

    static func f(_ value: CGFloat) -> String {
        let text = String(format: "%.2f", value)
        return text.contains(".") ? String(text.reversed().drop { $0 == "0" }.reversed()).trimmingCharacters(in: CharacterSet(charactersIn: ".")) : text
    }
}

@main
enum MakeIcon {
    /// How much of a tile the logo's grid takes.
    static let scale: CGFloat = 0.92

    static let document = """
    {
      "fill-specializations" : [
        { "value" : { "solid" : "srgb:0.10588,0.14902,0.17255,1.00000" } },
        { "appearance" : "dark", "value" : { "solid" : "srgb:0.10588,0.14902,0.17255,1.00000" } }
      ],
      "groups" : [
        {
          "layers" : [
            { "glass" : false, "image-name" : "cursor.png", "name" : "cursor" },
            { "glass" : false, "image-name" : "bars.png", "name" : "bars" },
            { "glass" : false, "image-name" : "tile.png", "name" : "tile" }
          ],
          "shadow" : { "kind" : "none", "opacity" : 0.5 },
          "specular" : false,
          "translucency" : { "enabled" : false, "value" : 0.5 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """

    static func png(_ side: Int, opaque: Bool, _ draw: (CGContext) -> Void) throws -> Data {
        let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        let size = CGFloat(side)
        if opaque {
            // The tile of the whole app family: ink with a light touch of ice from above.
            context.setFillColor(Logo.color(Logo.ink))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let ice = Logo.color(Logo.ice)
            let glass = CGGradient(colorsSpace: space, colors: [ice.copy(alpha: 0.16), ice.copy(alpha: 0.06)].compactMap { $0 } as CFArray, locations: [0, 1])
            if let glass { context.drawLinearGradient(glass, start: CGPoint(x: 0, y: size), end: .zero, options: []) }
        }
        context.translateBy(x: size / 2, y: size / 2)
        context.scaleBy(x: size / 100 * scale, y: size / 100 * scale)
        draw(context)
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return data
    }

    static func tile(_ side: Int) throws -> Data {
        try png(side, opaque: true) {
            Logo.drawBars(in: $0, Logo.ice)
            Logo.drawCursor(in: $0, Logo.lit)
        }
    }

    /// The logo with the name beside it, as outlines, so no font is needed to show it.
    static func wordmark(repository: URL, dark: Bool) throws -> String {
        let font = repository.appendingPathComponent("LocalWhisperUI/Resources/Fonts/IBMPlexSans-Variable.ttf")
        guard let base = (CTFontManagerCreateFontDescriptorsFromURL(font as CFURL) as? [CTFontDescriptor])?.first else { throw CocoaError(.fileReadCorruptFile) }
        let weight = [kCTFontVariationAttribute: [0x7767_6874: 600]] as CFDictionary // wght
        let face = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(base, weight), 46, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Local Whisper", attributes: [.font: face, .kern: -0.4]))
        var path = "", width: CGFloat = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            for index in 0..<CTRunGetGlyphCount(run) {
                var glyph = CGGlyph(), position = CGPoint.zero
                CTRunGetGlyphs(run, CFRange(location: index, length: 1), &glyph)
                CTRunGetPositions(run, CFRange(location: index, length: 1), &position)
                guard let outline = CTFontCreatePathForGlyph(face, glyph, nil) else { continue }
                let x = position.x + 92, y: CGFloat = 50 + CTFontGetCapHeight(face) / 2
                func p(_ point: CGPoint) -> String { "\(Logo.f(x + point.x)) \(Logo.f(y - point.y))" }
                outline.applyWithBlock { element in
                    let points = element.pointee.points
                    switch element.pointee.type {
                    case .moveToPoint: path += "M" + p(points[0])
                    case .addLineToPoint: path += "L" + p(points[0])
                    case .addQuadCurveToPoint: path += "Q" + p(points[0]) + " " + p(points[1])
                    case .addCurveToPoint: path += "C" + p(points[0]) + " " + p(points[1]) + " " + p(points[2])
                    case .closeSubpath: path += "Z"
                    @unknown default: break
                    }
                }
                width = max(width, x + outline.boundingBox.maxX)
            }
        }
        let text = dark ? Logo.paper : Logo.ink
        let mark = Logo.svg(bars: dark ? Logo.ice : Logo.ink, cursor: dark ? Logo.lit : Logo.accent)
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 14 \(Logo.f(width + 2)) 72\" role=\"img\" aria-label=\"Local Whisper\"><g transform=\"translate(41 50)\">\(mark)</g><path d=\"\(path)\" fill=\"#\(text)\"/></svg>\n"
    }

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else {
            FileHandle.standardError.write(Data("usage: make-icon <repository> <folder for the Mac icon>\n".utf8))
            exit(2)
        }
        let files = FileManager.default
        let repository = URL(fileURLWithPath: arguments[1], isDirectory: true)

        let assets = URL(fileURLWithPath: arguments[2], isDirectory: true).appendingPathComponent("AppIcon.icon/Assets", isDirectory: true)
        try files.createDirectory(at: assets, withIntermediateDirectories: true)
        try Data(document.utf8).write(to: assets.deletingLastPathComponent().appendingPathComponent("icon.json"))
        try png(1024, opaque: false) { Logo.drawBars(in: $0, Logo.ice) }.write(to: assets.appendingPathComponent("bars.png"))
        try png(1024, opaque: true) { _ in }.write(to: assets.appendingPathComponent("tile.png"))
        try png(1024, opaque: false) { Logo.drawCursor(in: $0, Logo.lit) }.write(to: assets.appendingPathComponent("cursor.png"))

        let doc = repository.appendingPathComponent("doc", isDirectory: true)
        let icon = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><linearGradient id=\"tile\" x2=\"0\" y2=\"1\"><stop stop-color=\"#35444D\"/><stop offset=\"1\" stop-color=\"#253138\"/></linearGradient><rect width=\"100\" height=\"100\" rx=\"23\" fill=\"url(#tile)\"/><g transform=\"translate(50 50) scale(\(Logo.f(scale)))\">\(Logo.svg(bars: Logo.ice, cursor: Logo.lit))</g></svg>\n"
        try icon.write(to: doc.appendingPathComponent("favicon.svg"), atomically: true, encoding: .utf8)
        try files.createDirectory(at: doc.appendingPathComponent("logo"), withIntermediateDirectories: true)
        for (name, dark) in [("dark", true), ("light", false)] {
            try wordmark(repository: repository, dark: dark).write(to: doc.appendingPathComponent("logo/\(name).svg"), atomically: true, encoding: .utf8)
        }

        // Every phone icon that is there, at the size it has.
        let mobile = repository.appendingPathComponent("src/flutter/local_whisper")
        var icons = [mobile.appendingPathComponent("assets/app_icon/app_icon_1024.png")]
        for folder in ["ios/Runner/Assets.xcassets/AppIcon.appiconset"] + ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"].map({ "android/app/src/main/res/mipmap-\($0)" }) {
            icons += try files.contentsOfDirectory(at: mobile.appendingPathComponent(folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }
        }
        for file in icons {
            guard let image = NSImageRep(contentsOf: file) else { continue }
            try tile(image.pixelsWide).write(to: file)
        }
        print("wrote the logo to \(icons.count) phone icons, doc/favicon.svg, and doc/logo")
    }
}
