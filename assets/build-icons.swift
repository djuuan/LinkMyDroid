#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Pure-vector CoreGraphics icon generator for LinkMyDroid & LinkMyDroid Cast.
// Crisp white background with bold jet-black (#0F1115) minimalist icons:
//   - macOS AppIcon:   Android Phone + little Wi-Fi icon
//   - Android Launcher: Laptop + little Wi-Fi icon
//   - macOS CastIcon:  Android Phone casting to display

let root = URL(fileURLWithPath: CommandLine.arguments[0])
    .deletingLastPathComponent()
    .deletingLastPathComponent()

let iconsDir = root.appendingPathComponent("assets/icons")
let macAssets = root.appendingPathComponent("mac/Resources/Assets.xcassets")
let androidRes = root.appendingPathComponent("android/app/src/main/res")

let fm = FileManager.default
let jetBlack = CGColor(srgbRed: 0.059, green: 0.067, blue: 0.082, alpha: 1.0) // #0F1115

func ensureDir(_ url: URL) throws {
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
}

func savePNG(_ image: CGImage, to url: URL) throws {
    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create destination \(url.path)"])
    }
    CGImageDestinationAddImage(dst, image, nil)
    if !CGImageDestinationFinalize(dst) {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to write \(url.path)"])
    }
}

func makeContext(size: Int) -> CGContext {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    return ctx
}

func drawCrispWhiteBackground(in ctx: CGContext, rect: CGRect) {
    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        CGColor(srgbRed: 0.965, green: 0.969, blue: 0.976, alpha: 1.0),
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

/// Draws a crisp, balanced little Wi-Fi symbol (origin dot + 2 concentric upward arcs).
func drawMiniWifi(in ctx: CGContext, origin: CGPoint, scale: CGFloat, color: CGColor = jetBlack) {
    let dotR = scale * 0.145
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: origin.x - dotR, y: origin.y - dotR, width: dotR * 2, height: dotR * 2))

    ctx.setStrokeColor(color)
    ctx.setLineCap(.round)
    ctx.setLineWidth(scale * 0.21)

    let startA = CGFloat.pi * 0.26
    let endA = CGFloat.pi * 0.74
    for r in [scale * 0.52, scale * 0.96] {
        ctx.addArc(center: origin, radius: r, startAngle: startA, endAngle: endA, clockwise: false)
        ctx.strokePath()
    }
}

/// macOS AppIcon master (1024x1024): Crisp white background + jet-black minimalist Android phone + little Wi-Fi icon.
func renderMacAndroidPhoneMaster(size: Int = 1024) -> CGImage {
    let ctx = makeContext(size: size)
    let s = CGFloat(size)
    drawCrispWhiteBackground(in: ctx, rect: CGRect(x: 0, y: 0, width: s, height: s))

    let lw = s * 0.050
    ctx.setStrokeColor(jetBlack)
    ctx.setFillColor(jetBlack)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Centered minimalist Android phone body
    let w = s * 0.37
    let h = s * 0.61
    let phoneRect = CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h)
    let phonePath = CGPath(roundedRect: phoneRect, cornerWidth: s * 0.072, cornerHeight: s * 0.072, transform: nil)
    ctx.setLineWidth(lw)
    ctx.addPath(phonePath)
    ctx.strokePath()

    // Subtle punch-hole camera dot at top center
    let camR = s * 0.019
    let camY = phoneRect.maxY - s * 0.082
    ctx.fillEllipse(in: CGRect(x: s / 2 - camR, y: camY - camR, width: camR * 2, height: camR * 2))

    // Little Wi-Fi icon cleanly centered inside the screen
    drawMiniWifi(in: ctx, origin: CGPoint(x: s / 2, y: s * 0.445), scale: s * 0.140)

    // Minimal Android bottom gesture pill
    let barY = phoneRect.minY + s * 0.076
    ctx.setLineWidth(lw * 0.56)
    ctx.move(to: CGPoint(x: s / 2 - s * 0.058, y: barY))
    ctx.addLine(to: CGPoint(x: s / 2 + s * 0.058, y: barY))
    ctx.strokePath()

    return ctx.makeImage()!
}

/// Android Launcher master (1024x1024): Crisp white background + jet-black minimalist Laptop + little Wi-Fi icon.
func renderAndroidLaptopMaster(size: Int = 1024) -> CGImage {
    let ctx = makeContext(size: size)
    let s = CGFloat(size)
    drawCrispWhiteBackground(in: ctx, rect: CGRect(x: 0, y: 0, width: s, height: s))

    let lw = s * 0.050
    ctx.setStrokeColor(jetBlack)
    ctx.setFillColor(jetBlack)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Centered minimalist Laptop display
    let sw = s * 0.54
    let sh = s * 0.35
    let screenRect = CGRect(x: (s - sw) / 2, y: s * 0.39, width: sw, height: sh)
    let screenPath = CGPath(roundedRect: screenRect, cornerWidth: s * 0.052, cornerHeight: s * 0.052, transform: nil)
    ctx.setLineWidth(lw)
    ctx.addPath(screenPath)
    ctx.strokePath()

    // Laptop base deck bar
    let baseY = s * 0.312
    ctx.setLineWidth(lw * 1.12)
    ctx.move(to: CGPoint(x: s * 0.165, y: baseY))
    ctx.addLine(to: CGPoint(x: s * 0.835, y: baseY))
    ctx.strokePath()

    // Little Wi-Fi icon cleanly centered inside the laptop screen
    drawMiniWifi(in: ctx, origin: CGPoint(x: s / 2, y: screenRect.minY + sh * 0.30), scale: s * 0.145)

    return ctx.makeImage()!
}

/// macOS CastIcon master (1024x1024): Crisp white background + jet-black phone casting to laptop screen.
func renderMinimalCastMaster(size: Int = 1024) -> CGImage {
    let ctx = makeContext(size: size)
    let s = CGFloat(size)
    let full = CGRect(x: 0, y: 0, width: s, height: s)
    drawCrispWhiteBackground(in: ctx, rect: full)
    let bgImage = ctx.makeImage()!

    let lw = s * 0.046
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let screenRect = CGRect(x: s * 0.34, y: s * 0.43, width: s * 0.45, height: s * 0.31)
    let screenPath = CGPath(roundedRect: screenRect, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)
    ctx.setStrokeColor(jetBlack)
    ctx.setLineWidth(lw)
    ctx.addPath(screenPath)
    ctx.strokePath()

    let basePath = CGMutablePath()
    basePath.move(to: CGPoint(x: s * 0.30, y: s * 0.365))
    basePath.addLine(to: CGPoint(x: s * 0.82, y: s * 0.365))
    ctx.setStrokeColor(jetBlack)
    ctx.setLineWidth(lw * 1.05)
    ctx.addPath(basePath)
    ctx.strokePath()

    let phoneRect = CGRect(x: s * 0.21, y: s * 0.21, width: s * 0.205, height: s * 0.34)
    let cutoutRect = CGRect(x: s * 0.14, y: s * 0.14, width: s * 0.44, height: s * 0.48)
    let cutoutPath = CGPath(roundedRect: cutoutRect, cornerWidth: s * 0.10, cornerHeight: s * 0.10, transform: nil)
    ctx.saveGState()
    ctx.addPath(cutoutPath)
    ctx.clip()
    ctx.draw(bgImage, in: full)
    ctx.restoreGState()

    let phonePath = CGPath(roundedRect: phoneRect, cornerWidth: s * 0.046, cornerHeight: s * 0.046, transform: nil)
    ctx.setStrokeColor(jetBlack)
    ctx.setLineWidth(lw)
    ctx.addPath(phonePath)
    ctx.strokePath()

    let waveOrigin = CGPoint(x: phoneRect.maxX - s * 0.01, y: phoneRect.maxY - s * 0.03)
    ctx.setStrokeColor(jetBlack)
    ctx.setLineWidth(lw * 0.78)
    for radius in [s * 0.088, s * 0.160] {
        ctx.addArc(center: waveOrigin, radius: radius, startAngle: -0.05, endAngle: .pi / 2 + 0.05, clockwise: false)
        ctx.strokePath()
    }

    return ctx.makeImage()!
}

func renderMacIcon(source: CGImage, pixelSize: Int) -> CGImage {
    let ctx = makeContext(size: pixelSize)
    let s = CGFloat(pixelSize)
    let margin = s * (100.0 / 1024.0)
    let rect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let radius = rect.width * 0.2237
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025, color: CGColor(gray: 0, alpha: 0.24))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(gray: 1.0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(source, in: rect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.09))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

func renderAndroidIcon(source: CGImage, pixelSize: Int, circular: Bool) -> CGImage {
    let ctx = makeContext(size: pixelSize)
    let s = CGFloat(pixelSize)
    let margin = s * 0.04
    let rect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let path = circular
        ? CGPath(ellipseIn: rect, transform: nil)
        : CGPath(roundedRect: rect, cornerWidth: rect.width * 0.22, cornerHeight: rect.height * 0.22, transform: nil)
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(source, in: rect)
    return ctx.makeImage()!
}

/// Monochrome Mac menu bar template glyph: minimalist Android phone + little Wi-Fi signal inside.
func renderMenuBarIcon(pixelSize: Int) -> CGImage {
    let ctx = makeContext(size: pixelSize)
    let s = CGFloat(pixelSize)
    let lw = max(1.3, s * 0.088)
    let black = CGColor(gray: 0, alpha: 1)
    ctx.setStrokeColor(black)
    ctx.setFillColor(black)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let w = s * 0.52
    let h = s * 0.82
    let phone = CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h)
    ctx.setLineWidth(lw)
    ctx.addPath(CGPath(roundedRect: phone, cornerWidth: s * 0.11, cornerHeight: s * 0.11, transform: nil))
    ctx.strokePath()

    drawMiniWifi(in: ctx, origin: CGPoint(x: s / 2, y: s * 0.39), scale: s * 0.21, color: black)

    return ctx.makeImage()!
}

func writeMacAppIconSet(master: CGImage, setName: String) throws {
    let setDir = macAssets.appendingPathComponent("\(setName).appiconset")
    try ensureDir(setDir)

    let specs: [(pt: Int, scale: Int)] = [
        (16, 1), (16, 2),
        (32, 1), (32, 2),
        (128, 1), (128, 2),
        (256, 1), (256, 2),
        (512, 1), (512, 2),
    ]
    var imagesJson: [[String: String]] = []
    for spec in specs {
        let px = spec.pt * spec.scale
        let fname = "\(setName)_\(spec.pt)x\(spec.pt)@\(spec.scale)x.png"
        try savePNG(renderMacIcon(source: master, pixelSize: px), to: setDir.appendingPathComponent(fname))
        imagesJson.append([
            "filename": fname,
            "idiom": "mac",
            "scale": "\(spec.scale)x",
            "size": "\(spec.pt)x\(spec.pt)",
        ])
    }
    let contents: [String: Any] = [
        "images": imagesJson,
        "info": ["author": "xcode", "version": 1],
    ]
    let data = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: setDir.appendingPathComponent("Contents.json"))
}

func writeMenuBarIconSet() throws {
    let setDir = macAssets.appendingPathComponent("MenuBarIcon.imageset")
    try ensureDir(setDir)
    for scale in [1, 2] {
        let px = 18 * scale
        let fname = "menubar@\(scale)x.png"
        try savePNG(renderMenuBarIcon(pixelSize: px), to: setDir.appendingPathComponent(fname))
    }
    let contents: [String: Any] = [
        "images": [
            ["filename": "menubar@1x.png", "idiom": "mac", "scale": "1x"],
            ["filename": "menubar@2x.png", "idiom": "mac", "scale": "2x"],
        ],
        "info": ["author": "xcode", "version": 1],
        "properties": ["template-rendering-intent": "template"],
    ]
    let data = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: setDir.appendingPathComponent("Contents.json"))
}

func writeAndroidIcons(master: CGImage) throws {
    let densities: [(name: String, px: Int)] = [
        ("mdpi", 48),
        ("hdpi", 72),
        ("xhdpi", 96),
        ("xxhdpi", 144),
        ("xxxhdpi", 192),
    ]
    for d in densities {
        let dir = androidRes.appendingPathComponent("mipmap-\(d.name)")
        try ensureDir(dir)
        try savePNG(renderAndroidIcon(source: master, pixelSize: d.px, circular: false), to: dir.appendingPathComponent("ic_launcher.png"))
        try savePNG(renderAndroidIcon(source: master, pixelSize: d.px, circular: true), to: dir.appendingPathComponent("ic_launcher_round.png"))
    }
}

try ensureDir(iconsDir)
try ensureDir(macAssets)
let rootContents = try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys])
try rootContents.write(to: macAssets.appendingPathComponent("Contents.json"))

let macPhoneMaster = renderMacAndroidPhoneMaster(size: 1024)
let androidLaptopMaster = renderAndroidLaptopMaster(size: 1024)
let castMaster = renderMinimalCastMaster(size: 1024)

try savePNG(macPhoneMaster, to: iconsDir.appendingPathComponent("linkmydroid-mac-master.png"))
try savePNG(androidLaptopMaster, to: iconsDir.appendingPathComponent("linkmydroid-android-master.png"))
try savePNG(castMaster, to: iconsDir.appendingPathComponent("linkmydroid-cast-master.png"))

try writeMacAppIconSet(master: macPhoneMaster, setName: "AppIcon")
try writeMacAppIconSet(master: castMaster, setName: "CastIcon")
try writeMenuBarIconSet()
try writeAndroidIcons(master: androidLaptopMaster)

print("Generated Mac (Android Phone + Wi-Fi) and Android (Laptop + Wi-Fi) icons.")
