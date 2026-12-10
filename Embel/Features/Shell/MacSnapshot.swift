#if DEBUG && os(macOS)
import AppKit

/// Debug builds only: pictures of the Mac window for checking its layout, with no screen-recording
/// permission needed, because the app draws its own window.
///
/// `-EmbelDebugSnapshot <name>` waits for the window to settle, draws it into
/// `<the app's container>/Data/tmp/EmbelSnapshots/<name>.png` (and an open sheet into
/// `<name>-sheet.png`) and quits. Optional:
/// `-EmbelDebugSnapshotWidth 960 -EmbelDebugSnapshotHeight 700` resize the window first, and
/// `-EmbelDebugSnapshotDelay 4` waits that many seconds (3 by default). Combine with
/// `-EmbelDebugSample YES -EmbelDebugScreen <screen>`.
enum MacSnapshot {
    @MainActor static func takeIfAsked() async {
        let defaults = UserDefaults.standard
        guard let name = defaults.string(forKey: "EmbelDebugSnapshot"), !name.isEmpty else { return }
        let delay = defaults.double(forKey: "EmbelDebugSnapshotDelay")
        let width = defaults.double(forKey: "EmbelDebugSnapshotWidth")
        let height = defaults.double(forKey: "EmbelDebugSnapshotHeight")
        do {
            try await Task.sleep(for: .seconds(delay > 0 ? delay : 3))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 400 }) else {
                Log.files.error("Debug snapshot: the window is not open")
                return
            }
            if width > 0, height > 0 {
                window.setContentSize(NSSize(width: width, height: height))
                try await Task.sleep(for: .seconds(1))
            }
            save(window, named: name)
            // A sheet is a window of its own, drawn over this one.
            if let sheet = window.attachedSheet { save(sheet, named: "\(name)-sheet") }
            NSApp.terminate(nil)
        } catch {
            // Cancelled: the window went away first.
        }
    }

    /// Draws the whole window, toolbar included (its frame view holds the title bar and the content).
    @MainActor private static func save(_ window: NSWindow, named name: String) {
        guard let frameView = window.contentView?.superview,
              let picture = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds)
        else {
            Log.files.error("Debug snapshot: the window could not be drawn")
            return
        }
        frameView.cacheDisplay(in: frameView.bounds, to: picture)
        let folder = FileManager.default.temporaryDirectory.appending(path: "EmbelSnapshots", directoryHint: .isDirectory)
        do {
            guard let data = picture.representation(using: .png, properties: [:]) else {
                Log.files.error("Debug snapshot: the picture could not be made")
                return
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: "\(name).png"))
        } catch {
            Log.files.error("Debug snapshot: not saved: \(Log.summary(of: error), privacy: .public)")
        }
    }
}
#endif
