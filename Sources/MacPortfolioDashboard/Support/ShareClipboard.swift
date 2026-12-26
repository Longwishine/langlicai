import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum ShareClipboard {
    struct PreparedImage: Sendable {
        let png: Data
        let tiff: Data
    }

    nonisolated static func preparePNG(_ data: Data) throws -> PreparedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CopyError.invalidImage }
        let tiff = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(tiff, UTType.tiff.identifier as CFString, 1, nil) else { throw CopyError.invalidImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CopyError.invalidImage }
        return PreparedImage(png: data, tiff: tiff as Data)
    }

    static func copyPNG(_ data: Data, to pasteboard: NSPasteboard = .general) throws {
        try copyPrepared(preparePNG(data), to: pasteboard)
    }

    static func copyPrepared(_ image: PreparedImage, to pasteboard: NSPasteboard = .general,
                             writer: (([NSPasteboardWriting]) -> Bool)? = nil) throws {
        let item = NSPasteboardItem()
        guard item.setData(image.png, forType: .png), item.setData(image.tiff, forType: .tiff) else { throw CopyError.writeFailed }
        // Materialize all previous types before clearContents. A failed commit
        // restores them; no render/validation failure ever reaches this point.
        let previous = (pasteboard.pasteboardItems ?? []).map { original in
            let snapshot = NSPasteboardItem()
            for type in original.types {
                if let data = original.data(forType: type) { snapshot.setData(data, forType: type) }
            }
            return snapshot
        }
        pasteboard.clearContents()
        let written = writer.map { $0([item]) } ?? pasteboard.writeObjects([item])
        guard written else {
            pasteboard.clearContents()
            _ = pasteboard.writeObjects(previous)
            throw CopyError.writeFailed
        }
    }

    enum CopyError: LocalizedError {
        case invalidImage, writeFailed
        var errorDescription: String? {
            switch self {
            case .invalidImage: return "分享图片未能生成，请重试。"
            case .writeFailed: return "暂时无法写入剪贴板，请重试。"
            }
        }
    }
}

struct ShareCopyConfirmationPopover: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("已复制到剪贴板", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text("打开微信、聊天或笔记应用，在输入框按 ⌘V 粘贴图片即可分享。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 280)
        .preferredColorScheme(.dark)
    }
}
