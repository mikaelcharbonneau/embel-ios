import ImageIO
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The few places where iPhone, iPad and Mac need different code, gathered here so the screens
// themselves stay the same on all three. A screen calls one of these instead of writing `#if`.
// When a new screen needs something that only one of the platforms has, add it here.

/// Which kind of device the app is running on, for words on screen.
enum Platform {
    #if os(macOS)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// "iPhone", "iPad" or "Mac", for a sentence that names the device ("on this Mac").
    @MainActor static var deviceName: String {
        #if os(macOS)
        return "Mac"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// "tap" on iPhone and iPad, "click" on Mac, inside a sentence.
    static var tap: String { isMac ? "click" : "tap" }

    /// The same word to start a sentence.
    static var tapCapitalized: String { isMac ? "Click" : "Tap" }

    /// Where a plan paid through Apple is changed or cancelled, to end a sentence that says so.
    static var subscriptionSettings: String {
        #if os(macOS)
        return "the App Store on your Mac: click your name, then Account Settings, then Manage beside Subscriptions"
        #else
        return "your iPhone’s Settings: tap your name, then Subscriptions"
        #endif
    }

    /// The same place, named without the steps.
    static var subscriptionSettingsShort: String {
        #if os(macOS)
        return "the App Store’s Account Settings on your Mac"
        #else
        return "your iPhone’s Settings"
        #endif
    }
}

// MARK: Pictures

#if canImport(UIKit)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

extension PlatformImage {
    /// A picture from decoded pixels, one pixel to a point.
    static func decoded(_ image: CGImage) -> PlatformImage {
        #if canImport(UIKit)
        return UIImage(cgImage: image)
        #else
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        #endif
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

/// Reading and redrawing picture files, where the upload rules ask for another format or size.
enum Pictures {
    /// The picture's size as it is shown (turned the way its file says), or `nil` when the data is
    /// not a picture.
    static func size(of data: Data) -> CGSize? {
        #if canImport(UIKit)
        return UIImage(data: data)?.size
        #else
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue
        else { return nil }
        // Orientations 5 to 8 are the picture turned on its side.
        let turned = ((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        #endif
    }

    /// The picture as PNG, keeping its transparency.
    static func png(from data: Data) -> Data? {
        #if canImport(UIKit)
        return UIImage(data: data)?.pngData()
        #else
        guard let image = upright(data, longestSide: nil) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        #endif
    }

    /// The picture as JPEG on a white ground (JPEG has no transparency), at most `longestSide`
    /// on its long side when given. Returns the file and the size it was drawn at.
    static func jpegOnWhite(from data: Data, longestSide: CGFloat? = nil, quality: CGFloat) -> (data: Data, size: CGSize)? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        let target: CGSize
        if let longestSide {
            let scale = min(1, longestSide / max(1, max(image.size.width, image.size.height)))
            target = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
            format.scale = 1
        } else {
            target = image.size
            format.scale = image.scale
        }
        let redrawn = UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = redrawn.jpegData(compressionQuality: quality) else { return nil }
        return (jpeg, target)
        #else
        guard let image = upright(data, longestSide: longestSide) else { return nil }
        let target = CGSize(width: image.width, height: image.height)
        guard
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: target))
        context.draw(image, in: CGRect(origin: .zero, size: target))
        guard
            let flat = context.makeImage(),
            let jpeg = NSBitmapImageRep(cgImage: flat).representation(using: .jpeg, properties: [.compressionFactor: NSNumber(value: Double(quality))])
        else { return nil }
        return (jpeg, target)
        #endif
    }

    #if !canImport(UIKit)
    /// The picture's pixels, turned the way its file says, scaled down to `longestSide` when given.
    private static func upright(_ data: Data, longestSide: CGFloat?) -> CGImage? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue
        else { return nil }
        let longest = max(width, height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(longest, longestSide ?? longest)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
    #endif
}

// MARK: Clipboard, sharing and saving

enum Clipboard {
    @MainActor static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// A file or a link handed to the system to save or send.
struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

#if canImport(UIKit)
/// The system share sheet, to save a file to Files or send it.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#else
/// On Mac a file is saved where the person chooses, and a link opens the system's Share menu.
@MainActor
enum MacShare {
    static func present(_ url: URL) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView else { return }
        if url.isFileURL {
            save(url, in: window)
        } else {
            // At the pointer, which is still by the button that asked.
            let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            NSSharingServicePicker(items: [url])
                .show(relativeTo: NSRect(origin: point, size: .zero), of: view, preferredEdge: .minY)
        }
    }

    /// Asks where to keep a copy of `url`, then writes it there.
    static func save(_ url: URL, in window: NSWindow? = nil) {
        guard let window = window ?? NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            // AppKit calls this on the main thread.
            MainActor.assumeIsolated {
                guard response == .OK, let destination = panel.url else { return }
                do {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.copyItem(at: url, to: destination)
                } catch {
                    Log.files.error("A file could not be saved where the person chose: \(Log.summary(of: error), privacy: .public)")
                    let alert = NSAlert()
                    alert.messageText = "The file couldn’t be saved there"
                    alert.informativeText = "Choose another folder and try again."
                    alert.beginSheetModal(for: window)
                }
            }
        }
    }
}
#endif

extension View {
    /// Hands a file or a link to the system when `item` is set: the share sheet on iPhone and iPad;
    /// on Mac a Save panel for a file and the Share menu for a link.
    func sharing(_ item: Binding<ExportedFile?>) -> some View {
        #if canImport(UIKit)
        return sheet(item: item) { file in ShareSheet(items: [file.url]) }
        #else
        return onChange(of: item.wrappedValue?.url) { _, url in
            guard let url else { return }
            item.wrappedValue = nil
            MacShare.present(url)
        }
        #endif
    }
}

// MARK: Bars and titles

extension ToolbarItemPlacement {
    /// The start of the bar: beside Back on iPhone and iPad, beside the window's title on Mac.
    static var barLeading: ToolbarItemPlacement {
        #if os(macOS)
        return .navigation
        #else
        return .topBarLeading
        #endif
    }

    /// The end of the bar.
    static var barTrailing: ToolbarItemPlacement {
        #if os(macOS)
        return .primaryAction
        #else
        return .topBarTrailing
        #endif
    }

    /// Where a full-screen editor's Close button goes: Cancel's place on iPhone and iPad; on Mac,
    /// where the editor fills the window, Back's place.
    static var barClose: ToolbarItemPlacement {
        #if os(macOS)
        return .navigation
        #else
        return .cancellationAction
        #endif
    }
}

extension View {
    /// A small title in the middle of the bar (iPhone and iPad; a Mac window has one kind of title).
    func inlineBarTitle() -> some View {
        #if os(macOS)
        return self
        #else
        return navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// No bar at all (iPhone and iPad; on Mac the window keeps its title bar).
    func barHidden() -> some View {
        #if os(macOS)
        return self
        #else
        return toolbar(.hidden, for: .navigationBar)
        #endif
    }

    /// A menu whose label is the whole button (an icon or a row). On Mac, without the frame and arrow a
    /// Mac draws around a menu's label; elsewhere unchanged.
    func plainMenu() -> some View {
        #if os(macOS)
        return self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        #else
        return self
        #endif
    }

    /// A screen that takes over: the whole screen on iPhone and iPad, a sheet on Mac.
    func cover<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(macOS)
        return sheet(isPresented: isPresented, content: content)
        #else
        return fullScreenCover(isPresented: isPresented, content: content)
        #endif
    }

    /// On Mac a sheet is as large as its content asks, and a scrolling page asks for almost
    /// nothing, so each sheet says its size; it also shows no title of its own, so the title is
    /// drawn at its top. On iPhone and iPad the system sizes and titles the sheet.
    func macSheet(_ title: String? = nil, width: CGFloat = 520, height: CGFloat = 420) -> some View {
        #if os(macOS)
        return safeAreaInset(edge: .top, spacing: 0) {
            if let title {
                Text(title)
                    .font(.embelTitleMedium)
                    .foregroundStyle(Tokens.Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Tokens.Space.s6)
                    .padding(.top, Tokens.Space.s5)
                    .padding(.bottom, Tokens.Space.s2)
                    .background(Tokens.Palette.bgCanvas)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        .background(Tokens.Palette.bgCanvas)
        #else
        return self
        #endif
    }
}

// MARK: Typing

extension View {
    /// A field for an email address: the email keyboard and no capital letters on iPhone and
    /// iPad. A Mac keyboard needs neither.
    func emailEntry() -> some View {
        #if os(macOS)
        return self
        #else
        return keyboardType(.emailAddress).textInputAutocapitalization(.never)
        #endif
    }

    /// No capital letter put in by the keyboard (iPhone and iPad).
    func plainEntry() -> some View {
        #if os(macOS)
        return self
        #else
        return textInputAutocapitalization(.never)
        #endif
    }

    /// Each word starts with a capital (iPhone and iPad).
    func nameEntry() -> some View {
        #if os(macOS)
        return self
        #else
        return textInputAutocapitalization(.words)
        #endif
    }

    /// Embel draws its own field borders; on Mac the system would add a second one.
    func embelFieldStyle() -> some View {
        #if os(macOS)
        return textFieldStyle(.plain)
        #else
        return self
        #endif
    }
}
