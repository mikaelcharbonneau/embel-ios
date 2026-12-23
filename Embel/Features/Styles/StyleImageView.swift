import ImageIO
import SwiftUI

/// Pictures for the Styles page and the moodboard: Unsplash photos from their own addresses (as
/// Unsplash's guidelines ask: never copied), stored pictures from their private route with the
/// person's login. Each is read once at a modest size and kept while the app runs.
actor StyleImages {
    static let shared = StyleImages()

    private let cache = NSCache<NSString, PlatformImage>()
    private var loading: [String: Task<PlatformImage?, Never>] = [:]

    init() { cache.countLimit = 200 }

    func image(for preview: BoardPicture.Preview, api: EmbelWebAPI?) async -> PlatformImage? {
        let key: String
        switch preview {
        case .remote(let url): key = url.absoluteString
        case .stored(let path): key = path
        case .local(let data): return Self.downsample(data)
        }
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let running = loading[key] { return await running.value }
        let task = Task<PlatformImage?, Never> {
            // A picture that can't be read shows its placeholder; why is in the log.
            do {
                switch preview {
                case .remote(let url):
                    return Self.downsample(try await URLSession.shared.data(from: url).0)
                case .stored(let path):
                    guard let api else { return nil }
                    return Self.downsample(try await api.styleImage(path: path))
                case .local(let bytes):
                    return Self.downsample(bytes)
                }
            } catch {
                if case .remote = preview, !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    Log.files.error("An Unsplash picture could not be read: \(Log.summary(of: error), privacy: .public)")
                }
                return nil
            }
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }

    /// At most 1000 pixels on the long side: enough for the board and the cards.
    private static func downsample(_ data: Data) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1000,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return PlatformImage.decoded(image)
    }
}

/// One picture, filling its frame. While it loads, its average colour (when known) or a sunken fill.
struct StyleImageView: View {
    let preview: BoardPicture.Preview?
    var colour: String?
    var contentMode: ContentMode = .fill
    @Environment(AppModel.self) private var app
    @State private var image: PlatformImage?
    /// The picture `image` shows.
    @State private var shown: BoardPicture.Preview?
    @State private var failed = false

    var body: some View {
        // The colour takes the size it is offered and the picture fills it as an overlay, so a
        // wide picture cannot push its tile wider than the grid column it sits in.
        placeholder
            .overlay {
                if let image {
                    Image(platformImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else if failed {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            // A picture that couldn't be read is tried again on the next visit.
            .visitTask(id: preview) {
                guard let preview, preview != shown else { return }
                let loaded = await StyleImages.shared.image(for: preview, api: app.backend?.webAPI)
                if Task.isCancelled { return }
                image = loaded
                shown = loaded == nil ? nil : preview
                failed = loaded == nil
            }
    }

    private var placeholder: Color {
        if let colour, SampleStyle.isHex(colour.lowercased()) {
            let (r, g, b) = SampleStyle.channels(colour.lowercased())
            return Color(red: r / 255, green: g / 255, blue: b / 255)
        }
        return Tokens.Palette.bgSunken
    }
}

/// The 8-point white grid behind Home and the moodboard, as on the web app.
struct WhiteGrid: View {
    var spacing: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width {
                path.addRect(CGRect(x: x, y: 0, width: 1, height: size.height))
                x += spacing
            }
            var y: CGFloat = 0
            while y <= size.height {
                path.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                y += spacing
            }
            context.fill(path, with: .color(.white))
        }
        .background(Tokens.Palette.bgCanvas)
        .accessibilityHidden(true)
    }
}
