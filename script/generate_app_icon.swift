import AppKit
import Foundation

// app-icon-source.png is the full-bleed composition of the Lite 1.3.10fix
// layers. AppIcon-Mac-Masked.png carries the separate rounded transparent Mac
// silhouette used by ICNS and the share preview.

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Sources/MacPortfolioDashboard/Resources")
let assetRoot = resources.appendingPathComponent("Assets.xcassets")
let appIconSet = assetRoot.appendingPathComponent("AppIcon.appiconset")
let previewSet = assetRoot.appendingPathComponent("AppIconPreview.imageset")
let sourceURL = assetRoot.appendingPathComponent("app-icon-source.png")
let macSourceURL = resources.appendingPathComponent("Brand/AppIcon-Mac-Masked.png")
let icnsURL = resources.appendingPathComponent("Brand/AppIcon-Dark.icns")

guard let source = NSImage(contentsOf: sourceURL),
      let macSource = NSImage(contentsOf: macSourceURL) else {
    fatalError("Cannot read the current Lite launcher artwork and Mac mask source")
}

func pngData(size: Int, from image: NSImage) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "IconGeneration", code: 1)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    image.draw(
        in: CGRect(x: 0, y: 0, width: size, height: size),
        from: CGRect(origin: .zero, size: image.size),
        operation: .copy,
        fraction: 1
    )
    NSGraphicsContext.restoreGraphicsState()

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGeneration", code: 2)
    }
    return data
}

func bigEndian32(_ value: Int) -> Data {
    var number = UInt32(value).bigEndian
    return withUnsafeBytes(of: &number) { Data($0) }
}

func fourCC(_ value: String) -> Data {
    Data(value.utf8)
}

try FileManager.default.createDirectory(at: appIconSet, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: previewSet, withIntermediateDirectories: true)

let rasterSizes = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]
for size in rasterSizes {
    try pngData(size: size, from: source).write(to: appIconSet.appendingPathComponent("icon-\(size).png"), options: .atomic)
}
try pngData(size: 1024, from: macSource).write(to: previewSet.appendingPathComponent("app-icon-preview.png"), options: .atomic)

// The Mac icon uses PNG payloads at every standard ICNS size. Keep a table of
// chunk offsets so Finder and older icon readers can locate each representation.
let iconRepresentations: [(String, Int)] = [
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
var chunks: [(String, Data)] = []
for (type, size) in iconRepresentations {
    chunks.append((type, try pngData(size: size, from: macSource)))
}
var table = Data()
for (type, png) in chunks {
    table.append(fourCC(type))
    table.append(bigEndian32(png.count + 8))
}
let toc = fourCC("TOC ") + bigEndian32(table.count + 8) + table
let chunkBytes = chunks.reduce(into: Data()) { result, chunk in
    result.append(fourCC(chunk.0))
    result.append(bigEndian32(chunk.1.count + 8))
    result.append(chunk.1)
}
let icns = fourCC("icns") + bigEndian32(toc.count + chunkBytes.count + 8) + toc + chunkBytes
try icns.write(to: icnsURL, options: .atomic)

print("Generated current Lite artwork in AppIcon.appiconset, AppIconPreview, and \(icnsURL.path)")
