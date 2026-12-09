import CryptoKit
import Foundation
import UIKit

/// A picture from the Library waiting in a prompt or reply box. Sending uploads it as an ordinary
/// attached file, the same upload the web app uses for a file from the device, so the server's
/// checks and limits apply unchanged (docs/home-prompt-inputs.md in the web app's repository).
struct AttachedPicture: Identifiable, Hashable, Sendable {
    let id = UUID()
    /// The Library file it came from, so one picture is not added twice.
    let assetId: String
    let name: String
    let mimeType: String
    let data: Data
    let contentHash: String
    /// Kept for retries: the same key returns the first upload, never a second file.
    let requestKey = UUID()

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What a brand's files may hold, as the web app's attachment policy states it.
enum AttachmentLimits {
    static let maxFiles = 5
    static let maxFileBytes = 10_485_760
    static let maxTotalBytes = 26_214_400

    /// How many more pictures fit in a box that already holds `held`.
    static func room(held: [AttachedPicture]) -> Int { max(0, maxFiles - held.count) }

    /// How many more files fit in a brand that already holds `alreadyHeld`.
    static func room(alreadyHeld: Int) -> Int { max(0, maxFiles - alreadyHeld) }
}

enum AttachmentError: Error {
    /// The picture cannot be made into a PNG or JPEG within the size limit.
    case doesNotFit
}

extension AttachedPicture {
    /// Makes a Library picture into a file the upload accepts. A PNG or JPEG within the size
    /// limit is passed on untouched; a WebP is redrawn as PNG, and a picture over the limit as
    /// JPEG (on white, since JPEG has no transparency).
    /// `taken` holds the names already in the box: a clash gets " 2", " 3"… before the extension.
    static func make(
        from entry: LibraryEntry, data: Data, mimeType: String, taken: Set<String> = []
    ) throws -> AttachedPicture {
        var bytes = data
        var mime = mimeType
        let accepted = ["image/png", "image/jpeg"].contains(mime)
        if !accepted || bytes.count > AttachmentLimits.maxFileBytes {
            guard let image = UIImage(data: data) else { throw AttachmentError.doesNotFit }
            if !accepted, let png = image.pngData(), png.count <= AttachmentLimits.maxFileBytes {
                bytes = png
                mime = "image/png"
            } else if let jpeg = onWhite(image).jpegData(compressionQuality: 0.9),
                      jpeg.count <= AttachmentLimits.maxFileBytes {
                bytes = jpeg
                mime = "image/jpeg"
            } else {
                throw AttachmentError.doesNotFit
            }
        }
        guard !bytes.isEmpty else { throw AttachmentError.doesNotFit }
        return AttachedPicture(
            assetId: entry.item.id,
            name: uniqueName(fileName(brand: entry.brandName, name: entry.name, mimeType: mime), taken: taken),
            mimeType: mime,
            data: bytes,
            contentHash: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        )
    }

    /// "Kestrel Logo concept 3.png": the brand and the Library's own name for the picture.
    static func fileName(brand: String, name: String, mimeType: String) -> String {
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        let words = "\(brand) \(name)"
            .components(separatedBy: forbidden).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let base = String(words.prefix(240))
        return "\(base.isEmpty ? "Library image" : base).\(mimeType == "image/jpeg" ? "jpg" : "png")"
    }

    static func uniqueName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name), let dot = name.lastIndex(of: ".") else { return name }
        let base = name[..<dot], ext = name[dot...]
        var number = 2
        while taken.contains("\(base) \(number)\(ext)") { number += 1 }
        return "\(base) \(number)\(ext)"
    }

    private static func onWhite(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: image.size))
            image.draw(at: .zero)
        }
    }
}
