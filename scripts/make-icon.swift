// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

// Draws the app icon and writes it as an Icon Composer document (.icon) for actool:
//   swiftc -parse-as-library scripts/make-icon.swift -o /tmp/make-icon
//   /tmp/make-icon AppIcon.icon [preview.png]
//   xcrun actool "$PWD/AppIcon.icon" --compile "$PWD/out" --app-icon AppIcon --include-all-app-icons \
//     --output-partial-info-plist "$PWD/out/icon.plist" --platform macosx --target-device mac \
//     --minimum-deployment-target 26.0 --development-region en --enable-on-demand-resources NO
// The results live in src/whisper_voice/assets/LocalWhisper.icns and LocalWhisperUI/Resources/Assets.car, so
// building the app needs no Xcode. The tile is one opaque layer with glass, shadow and specular off: macOS lifts a plain .icns into its own
// glass and swaps the tile for a black gradient in dark mode.
import AppKit

@main
enum MakeIcon {
    static let ink = CGColor(srgbRed: 0x1B / 255.0, green: 0x26 / 255.0, blue: 0x2C / 255.0, alpha: 1)
    static let ice = CGColor(srgbRed: 0xBB / 255.0, green: 0xE1 / 255.0, blue: 0xFA / 255.0, alpha: 1)
    static let accent = CGColor(srgbRed: 0x32 / 255.0, green: 0x82 / 255.0, blue: 0xB8 / 255.0, alpha: 1)
    static let side = 1024

    static let document = """
    {
      "fill-specializations" : [
        { "value" : { "solid" : "srgb:0.10588,0.14902,0.17255,1.00000" } },
        { "appearance" : "dark", "value" : { "solid" : "srgb:0.10588,0.14902,0.17255,1.00000" } }
      ],
      "groups" : [
        {
          "layers" : [ { "glass" : false, "image-name" : "mark.png", "name" : "mark" } ],
          "shadow" : { "kind" : "none", "opacity" : 0.5 },
          "specular" : false,
          "translucency" : { "enabled" : false, "value" : 0.5 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }

    """

    /// Your voice as bars, then the cursor it becomes text at. Drawn on a 100 grid, y down.
    static func drawMark(in context: CGContext) {
        context.setFillColor(ice)
        for (x, height) in [(25.0, 20.0), (35.5, 42.0), (46.0, 28.0), (56.5, 36.0)] {
            let bar = CGRect(x: x - 3.4, y: 50 - height / 2, width: 6.8, height: height)
            context.addPath(CGPath(roundedRect: bar, cornerWidth: 3.4, cornerHeight: 3.4, transform: nil))
        }
        context.fillPath()

        context.setStrokeColor(accent)
        context.setLineWidth(6)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 67.5, y: 25.5))
        context.addQuadCurve(to: CGPoint(x: 74, y: 30.5), control: CGPoint(x: 73.5, y: 25.5))
        context.addQuadCurve(to: CGPoint(x: 80.5, y: 25.5), control: CGPoint(x: 74.5, y: 25.5))
        context.move(to: CGPoint(x: 74, y: 30))
        context.addLine(to: CGPoint(x: 74, y: 70))
        context.move(to: CGPoint(x: 67.5, y: 74.5))
        context.addQuadCurve(to: CGPoint(x: 74, y: 69.5), control: CGPoint(x: 73.5, y: 74.5))
        context.addQuadCurve(to: CGPoint(x: 80.5, y: 74.5), control: CGPoint(x: 74.5, y: 74.5))
        context.strokePath()
    }

    static func icon() -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let glass = CGGradient(colorsSpace: space, colors: [ice.copy(alpha: 0.16) ?? ice, ice.copy(alpha: 0.06) ?? ice] as CFArray, locations: [0, 0.5])
        else { return nil }
        let size = CGFloat(side)
        context.setFillColor(ink)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.drawLinearGradient(glass, start: CGPoint(x: 0, y: size), end: .zero, options: [.drawsAfterEndLocation])
        context.translateBy(x: 0, y: size)
        context.scaleBy(x: 1, y: -1)
        // The tile was drawn 94 wide on the grid, so the layer that fills it is that much closer.
        context.scaleBy(x: size / 94, y: size / 94)
        context.translateBy(x: -3, y: -3)
        // The bars and the cursor weigh the same on both sides of the tile.
        context.translateBy(x: 50 - (21.6 + 83.5) / 2, y: 0)
        drawMark(in: context)
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else {
            FileHandle.standardError.write(Data("usage: make-icon <out.icon> [preview.png]\n".utf8))
            exit(2)
        }
        let out = URL(fileURLWithPath: arguments[1], isDirectory: true)
        do {
            let assets = out.appendingPathComponent("Assets", isDirectory: true)
            try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
            try Data(document.utf8).write(to: out.appendingPathComponent("icon.json"))
            guard let layer = icon() else { throw CocoaError(.fileWriteUnknown) }
            try layer.write(to: assets.appendingPathComponent("mark.png"))
            if arguments.count > 2 { try layer.write(to: URL(fileURLWithPath: arguments[2])) }
        } catch {
            FileHandle.standardError.write(Data("icon rendering failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
