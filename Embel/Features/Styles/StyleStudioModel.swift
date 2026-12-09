import Foundation
import Observation
import UIKit

/// A picture on the moodboard, as the screen holds it: where it is, its note, how to show it, and
/// what is needed to send it again if adding it failed.
struct BoardPicture: Identifiable, Hashable {
    enum Origin: Hashable {
        /// From Stock: the search result, whose signed token adds it to the board.
        case stock(StockPhoto)
        /// From the Library: the file version to copy.
        case library(versionId: String)
        /// From the device: the bytes to upload.
        case upload(data: Data, mimeType: String, name: String)
        /// Already on the board on the server (an opened style).
        case stored(kind: String)

        var fromLibrary: Bool {
            switch self {
            case .library: true
            case .stored(let kind): kind == "library"
            default: false
            }
        }
    }

    enum Preview: Hashable {
        /// A public address (Unsplash).
        case remote(URL)
        /// The private route of a stored picture, read with the person's login.
        case stored(String)
        /// Bytes on this device, until the server has its copy.
        case local(Data)
    }

    let id: String
    /// Stops one picture being added twice: "stock:<id>", "library:<version>", "upload:<uuid>".
    let key: String
    var x: Int
    var y: Int
    var w: Int
    var z: Int
    var note: String?
    let label: String
    /// Height over width.
    let aspect: CGFloat
    var preview: Preview
    let origin: Origin
    /// The picture's average colour, used by the sample palette (stock photos only).
    let colour: String?
    /// On the server already.
    var sent: Bool

    var credit: StockPhoto? {
        if case .stock(let photo) = origin { return photo }
        return nil
    }
}

/// Create a custom style: the moodboard, then Rules and Preview, saved to the workspace as the person
/// works, the way the web app's screen saves (one request at a time, a short pause before a save).
@MainActor
@Observable
final class StyleStudioModel {
    enum Step { case board, rules, preview }
    enum Status: Equatable { case ready, loading, failedToOpen }
    /// Why saving stopped.
    enum SaveProblem: Equatable {
        case failed
        case changedElsewhere
        case signedOut

        var message: String {
            switch self {
            case .failed: "Couldn’t save your latest changes. Try again."
            case .changedElsewhere: "This style changed in another window. Close it and open it again."
            case .signedOut: "You’re signed out. Sign in again to keep saving."
            }
        }
    }

    /// The board's size in points: pictures stay inside it.
    static let canvas = CGSize(width: 1400, height: 1000)
    static let newPictureWidth = 200

    let styleId: String
    /// Opening an existing style: its name, for the title ("Edit <name>").
    let openedName: String?
    private(set) var status: Status = .ready
    var step: Step = .board
    private(set) var board: [BoardPicture] = []
    var selectedId: String?
    private(set) var boardNote: String?
    var draft = ""
    private(set) var name = "Untitled style"
    private(set) var palette: [StylePaletteColour] = []
    private(set) var rules: [StyleRule] = []
    private(set) var built = false
    private(set) var building = false
    private(set) var sampleSeed = 0
    /// A message about the board (a picture that couldn't be added, the board is full).
    var notice: String?
    private(set) var saveProblem: SaveProblem?
    /// A save or an add is under way or waiting for its pause.
    private(set) var saving = false

    @ObservationIgnored private let api: EmbelWebAPI?
    @ObservationIgnored private var created: Bool
    @ObservationIgnored private var revision: Int?
    @ObservationIgnored private var builtRules: [StyleRule] = []
    @ObservationIgnored private var dirtyItems: [String: StyleChanges.Item] = [:]
    @ObservationIgnored private var removedIds: Set<String> = []
    @ObservationIgnored private var fieldsDirty = false
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var queued = 0
    @ObservationIgnored private var pausing = false

    /// A new style: nothing is saved until the first picture lands.
    init(api: EmbelWebAPI?) {
        self.api = api
        styleId = UUID().uuidString.lowercased()
        openedName = nil
        created = false
    }

    /// An existing style, read from the server by `open()`.
    init(api: EmbelWebAPI?, opening summary: CustomStyleSummary) {
        self.api = api
        styleId = summary.id.lowercased()
        openedName = summary.name
        created = true
        status = .loading
    }

    var canBuild: Bool { board.count >= StyleLimits.minImagesToBuild }
    var keysOnBoard: Set<String> { Set(board.map(\.key)) }
    var selected: BoardPicture? { board.first { $0.id == selectedId } }
    var prompt: String { SampleStyle.prompt(name: name, rules: rules) }
    var rulesEdited: Bool {
        rules.count != builtRules.count || zip(rules, builtRules).contains { $0.id != $1.id || $0.text != $1.text || $0.level != $1.level }
    }

    // MARK: Opening

    func open() async {
        guard let api, status != .ready else { return }
        status = .loading
        do {
            let detail = try await api.style(id: styleId)
            apply(detail)
            status = .ready
        } catch is CancellationError {
        } catch {
            status = .failedToOpen
        }
    }

    private func apply(_ detail: CustomStyleDetail) {
        let style = detail.style
        revision = style.revision
        name = style.name
        palette = style.palette
        rules = style.rules
        builtRules = style.rules
        boardNote = style.boardNote
        built = !style.rules.isEmpty
        step = built ? .rules : .board
        board = detail.board.map { item in
            let preview: BoardPicture.Preview
            if let address = item.previewUrl, address.hasPrefix("https://"), let url = URL(string: address) {
                preview = .remote(url)
            } else {
                preview = .stored(item.previewUrl ?? "/api/styles/\(styleId)/items/\(item.id)/image")
            }
            let key = item.source.photo.map { "stock:\($0.id)" } ?? "stored:\(item.id)"
            return BoardPicture(
                id: item.id, key: key, x: item.x, y: item.y, w: item.w, z: item.z, note: item.note,
                label: item.label, aspect: item.aspect, preview: preview,
                origin: item.source.photo.map { BoardPicture.Origin.stock($0) }
                    ?? BoardPicture.Origin.stored(kind: item.source.origin ?? "upload"),
                colour: item.source.photo?.colour, sent: true
            )
        }
    }

    // MARK: The board

    /// Adds a picture where it lands best: a loose cascade that stays in view.
    func add(
        key: String, label: String, aspect: CGFloat, preview: BoardPicture.Preview,
        origin: BoardPicture.Origin, colour: String?
    ) {
        if let existing = board.first(where: { $0.key == key }) {
            selectedId = existing.id
            return
        }
        guard board.count < StyleLimits.maxImages else {
            notice = "The board holds up to \(StyleLimits.maxImages) images. Remove one to add another."
            return
        }
        let slot = Self.cascade(board.count)
        let picture = BoardPicture(
            id: UUID().uuidString.lowercased(), key: key, x: slot.x, y: slot.y, w: Self.newPictureWidth,
            z: topZ + 1, note: nil, label: label, aspect: max(0.2, min(5, aspect)), preview: preview,
            origin: origin, colour: colour, sent: false
        )
        board.append(picture)
        selectedId = picture.id
        send(picture)
    }

    func addStock(_ photo: StockPhoto) {
        add(
            key: "stock:\(photo.id)", label: photo.label,
            aspect: CGFloat(photo.height) / CGFloat(max(1, photo.width)),
            preview: .remote(photo.imageUrl), origin: .stock(photo), colour: photo.colour
        )
    }

    func addLibrary(versionId: String, label: String, data: Data) {
        let size = UIImage(data: data)?.size ?? CGSize(width: 1, height: 1)
        add(
            key: "library:\(versionId.lowercased())", label: label,
            aspect: size.height / max(1, size.width), preview: .local(data),
            origin: .library(versionId: versionId), colour: nil
        )
    }

    /// `key` names this upload, so adding it again after removing it uses the same one.
    func addUpload(key: String, data: Data, mimeType: String, name: String, size: CGSize) {
        add(
            key: key, label: name,
            aspect: size.height / max(1, size.width), preview: .local(data),
            origin: .upload(data: data, mimeType: mimeType, name: name), colour: nil
        )
    }

    func moveBy(_ id: String, dx: CGFloat, dy: CGFloat) {
        guard let index = board.firstIndex(where: { $0.id == id }) else { return }
        let picture = board[index]
        let height = Int((CGFloat(picture.w) * picture.aspect).rounded())
        let x = Int((CGFloat(picture.x) + dx).rounded())
        let y = Int((CGFloat(picture.y) + dy).rounded())
        board[index].x = max(0, min(Int(Self.canvas.width) - picture.w, x))
        board[index].y = max(0, min(max(0, Int(Self.canvas.height) - height), y))
        changed(item: index)
    }

    /// Brings a picture to the front and selects it.
    func select(_ id: String?) {
        selectedId = id
        guard let id, let index = board.firstIndex(where: { $0.id == id }) else { return }
        let top = topZ
        if board[index].z < top || board.filter({ $0.z == top }).count > 1 {
            board[index].z = top + 1
            changed(item: index)
        }
    }

    func remove(_ id: String) {
        guard let index = board.firstIndex(where: { $0.id == id }) else { return }
        let picture = board.remove(at: index)
        if selectedId == id { selectedId = nil }
        dirtyItems[id] = nil
        // A picture the server never got needs no removal.
        if picture.sent {
            removedIds.insert(id)
            scheduleSave()
        }
    }

    /// The composer's Send: a note on the selected picture, or on the whole board when none is.
    func sendNote() {
        let note = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StyleLimits.noteMaxLength))
        guard !note.isEmpty else { return }
        draft = ""
        if let selectedId, let index = board.firstIndex(where: { $0.id == selectedId }) {
            board[index].note = note
            changed(item: index)
        } else {
            boardNote = note
            fieldsDirty = true
            scheduleSave()
        }
    }

    // MARK: Rules and preview

    func build() {
        guard canBuild, !building else { return }
        building = true
        let pictures = board
        Task {
            // A short pause, as on the web, so the busy state is visible.
            try? await Task.sleep(for: .milliseconds(900))
            applyBuild(pictures)
            building = false
            step = .rules
            selectedId = nil
        }
    }

    func rebuild() { applyBuild(board) }

    private func applyBuild(_ pictures: [BoardPicture]) {
        let style = SampleStyle.build(
            labels: pictures.map(\.label),
            colours: pictures.compactMap(\.colour),
            hasBranding: pictures.contains { $0.origin.fromLibrary }
        )
        // Rebuilding keeps the name the first build gave.
        if !built { name = style.name }
        palette = style.palette
        rules = style.rules
        builtRules = style.rules
        built = true
        fieldsDirty = true
        scheduleSave()
    }

    func cycle(_ ruleId: String) {
        guard let index = rules.firstIndex(where: { $0.id == ruleId }) else { return }
        rules[index].level = rules[index].level.next
        rulesChanged()
    }

    func edit(_ ruleId: String, text: String) {
        guard let index = rules.firstIndex(where: { $0.id == ruleId }) else { return }
        rules[index].text = String(text.prefix(StyleLimits.ruleMaxLength))
        // An edited rule is the person's own, so it is no longer marked as guessed.
        rules[index].inferred = false
        rulesChanged()
    }

    func removeRule(_ ruleId: String) {
        rules.removeAll { $0.id == ruleId }
        rulesChanged()
    }

    func addRule(_ heading: StyleRuleHeading) {
        guard rules.filter({ $0.heading == heading }).count < StyleLimits.rulesPerHeadingMax else { return }
        let rule = StyleRule(id: UUID().uuidString.lowercased(), heading: heading, level: .should, text: "", inferred: false)
        // Added at the end of its heading, so the order under each heading is kept.
        if let last = rules.lastIndex(where: { $0.heading == heading }) {
            rules.insert(rule, at: last + 1)
        } else {
            rules.append(rule)
        }
        rulesChanged()
    }

    func regenerate() { sampleSeed += 1 }

    private func rulesChanged() {
        fieldsDirty = true
        scheduleSave()
    }

    // MARK: Saving

    /// Save style: marks the style saved once everything before it is saved. True when it worked.
    func saveStyle() async -> Bool {
        await flush(status: .saved)
        return saveProblem == nil
    }

    /// Waits for what is still being saved. True when nothing was lost.
    func finish() async -> Bool {
        await flush(status: nil)
        return saveProblem == nil
    }

    func retry() {
        saveProblem = nil
        for picture in board where !picture.sent { send(picture) }
        scheduleSave(after: .zero)
    }

    private var topZ: Int { board.map(\.z).max() ?? 0 }

    private static func cascade(_ count: Int) -> (x: Int, y: Int) {
        let slots = [(48, 88), (296, 64), (544, 104), (120, 336), (392, 312), (640, 352)]
        let slot = slots[count % slots.count]
        let round = count / slots.count
        return (slot.0 + round * 24, slot.1 + round * 24)
    }

    private func changed(item index: Int) {
        let picture = board[index]
        // A picture still on its way is sent with its latest place.
        guard picture.sent else { return }
        dirtyItems[picture.id] = StyleChanges.Item(
            id: picture.id, x: picture.x, y: picture.y, w: picture.w, z: picture.z, note: picture.note ?? ""
        )
        scheduleSave()
    }

    private func scheduleSave(after delay: Duration = .milliseconds(600)) {
        pause?.cancel()
        saving = true
        pausing = true
        pause = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.pausing = false
            self.enqueueSave(status: nil)
        }
    }

    private func flush(status newStatus: StyleStatus?) async {
        pause?.cancel()
        pausing = false
        if saveProblem == nil {
            if newStatus != nil { fieldsDirty = true }
            enqueueSave(status: newStatus)
        }
        await queue?.value
        saving = queued > 0 || pausing
    }

    /// Runs one piece of saving after the ones before it, so revisions follow each other.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = queue
        queued += 1
        saving = true
        queue = Task { [weak self] in
            await previous?.value
            await work()
            guard let self else { return }
            self.queued -= 1
            if self.queued == 0, !self.pausing { self.saving = false }
        }
    }

    private func ensureCreated(_ api: EmbelWebAPI) async throws {
        guard !created else { return }
        let detail = try await api.createStyle(id: styleId)
        created = true
        revision = detail.style.revision
    }

    private func send(_ picture: BoardPicture) {
        guard let api else { return }
        enqueue { [weak self] in
            guard let self, self.saveProblem == nil else { return }
            // Removed while waiting: nothing to send.
            guard let current = self.board.first(where: { $0.id == picture.id }) else { return }
            let place = StylePlacement(x: current.x, y: current.y, w: current.w, z: current.z)
            do {
                try await self.ensureCreated(api)
                let detail: CustomStyleDetail
                switch picture.origin {
                case .stock(let photo):
                    guard let token = photo.token else { throw WebAPIError.refused("invalid_input") }
                    detail = try await api.addStockItem(styleId: self.styleId, itemId: picture.id, at: place, token: token)
                case .library(let versionId):
                    detail = try await api.addLibraryItem(styleId: self.styleId, itemId: picture.id, at: place, assetVersionId: versionId)
                case .upload(let data, let mimeType, let name):
                    detail = try await api.addUploadItem(
                        styleId: self.styleId, itemId: picture.id, at: place, data: data, mimeType: mimeType, name: name
                    )
                case .stored:
                    return
                }
                self.revision = detail.style.revision
                guard let index = self.board.firstIndex(where: { $0.id == picture.id }) else {
                    // Removed while it was being added: remove it on the server too.
                    self.removedIds.insert(picture.id)
                    self.scheduleSave()
                    return
                }
                self.board[index].sent = true
                // Moved or given a note while it was on its way.
                let now = self.board[index]
                if now.x != place.x || now.y != place.y || now.z != place.z || now.note != nil { self.changed(item: index) }
            } catch {
                self.failed(adding: picture, error)
            }
        }
    }

    private func failed(adding picture: BoardPicture, _ error: Error) {
        if error is CancellationError { return }
        switch error as? WebAPIError {
        case .refused(let code) where code != "style_changed" && code != "internal_error":
            // The server refused this picture: it comes off the board.
            board.removeAll { $0.id == picture.id }
            if selectedId == picture.id { selectedId = nil }
            notice = code == "style_full"
                ? "A moodboard holds up to \(StyleLimits.maxImages) images. Remove one to add another."
                : "“\(Wording.shortened(picture.label))” couldn’t be added. Try another picture."
        default:
            stop(error)
        }
    }

    private func stop(_ error: Error) {
        switch error as? WebAPIError {
        case .signedOut: saveProblem = .signedOut
        case .refused(.some("style_changed")): saveProblem = .changedElsewhere
        default: saveProblem = .failed
        }
    }

    private func enqueueSave(status newStatus: StyleStatus?) {
        guard let api else { return }
        enqueue { [weak self] in
            guard let self, self.saveProblem == nil else { return }
            var changes = StyleChanges(expectedRevision: self.revision)
            if self.fieldsDirty || newStatus != nil {
                let trimmed = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
                var fields = StyleChanges.Fields(
                    name: String((trimmed.isEmpty ? "Untitled style" : trimmed).prefix(StyleLimits.nameMaxLength)),
                    status: newStatus,
                    boardNote: self.boardNote ?? ""
                )
                if self.built {
                    fields.palette = self.palette
                    // Rules with no words yet are left out until they have some.
                    fields.rules = self.rules.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        .map { var rule = $0; rule.text = rule.text.trimmingCharacters(in: .whitespacesAndNewlines); return rule }
                    fields.stylePrompt = self.prompt
                }
                changes.style = fields
            }
            changes.upsertItems = Array(self.dirtyItems.values)
            changes.removeItemIds = Array(self.removedIds)
            guard !changes.isEmpty else { return }
            // Nothing on the server yet and nothing to keep: no draft is made.
            if !self.created, self.board.isEmpty, newStatus == nil { return }
            let sentItems = self.dirtyItems
            let sentRemovals = self.removedIds
            let sentFields = self.fieldsDirty
            self.fieldsDirty = false
            self.dirtyItems = [:]
            self.removedIds = []
            do {
                try await self.ensureCreated(api)
                changes.expectedRevision = self.revision
                let detail = try await api.saveStyle(id: self.styleId, changes: changes)
                self.revision = detail.style.revision
            } catch {
                if error is CancellationError { return }
                // Kept, so Try again sends them.
                self.fieldsDirty = self.fieldsDirty || sentFields
                self.dirtyItems.merge(sentItems) { newer, _ in newer }
                self.removedIds.formUnion(sentRemovals)
                self.stop(error)
            }
        }
    }
}
