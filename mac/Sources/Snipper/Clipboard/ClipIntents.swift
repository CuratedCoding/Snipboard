import AppIntents
import AppKit
import CoreTransferable

// The handoff Siri looks for. Siri doesn't read the screen: it asks the app in front what's on screen (an App
// Entity the app has attached to its window) and takes it as plain text, and it calls the app's App Intents to do
// things there. SnipBoard offers:
//   • the selected clipboard tile, as on-screen content Siri can read (ClipTileEntity, attached to the panel);
//   • "Add to SnipBoard clipboard": Siri hands text back and it becomes a new tile at the top, without opening a window;
//   • "Get the selected SnipBoard tile": the selected tile's text, for Siri or Shortcuts.
// The system only finds these through metadata that Xcode's build tools generate (see make-app.sh).

/// One text tile of clipboard history.
struct ClipTileEntity: AppEntity, Transferable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Clipboard Tile"
    static let defaultQuery = ClipTileQuery()

    let id: UUID
    let text: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(String(text.prefix(80)))")
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.text)
    }

    /// The tile with this id, when it has text.
    static func make(_ id: UUID) -> ClipTileEntity? {
        guard let item = ClipStore.shared.item(id), item.hasPlainText, item.kind != .files, item.kind != .image,
              let text = ClipStore.shared.plainText(of: item), !text.isEmpty else { return nil }
        return ClipTileEntity(id: id, text: text)
    }
}

struct ClipTileQuery: EntityQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [ClipTileEntity] {
        identifiers.compactMap { ClipTileEntity.make($0) }
    }
    @MainActor func suggestedEntities() async throws -> [ClipTileEntity] {
        ClipStore.shared.items.prefix(20).compactMap { ClipTileEntity.make($0.id) }
    }
}

/// Siri (or Shortcuts) hands text back: it becomes a new tile at the top. Runs in the background; no window opens.
struct AddClipTileIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to SnipBoard Clipboard"
    static let description = IntentDescription("Adds text to SnipBoard's clipboard history as a new tile at the top.")
    static let openAppWhenRun = false

    @Parameter(title: "Text") var text: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        ClipSiriBridge.addTile(text, from: "intent")
        return .result(dialog: "Added to the SnipBoard clipboard.")
    }
}

/// The selected clipboard tile's text (the top tile when the clipboard is closed).
struct GetSelectedClipTileIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Selected SnipBoard Tile"
    static let description = IntentDescription("Returns the text of the tile selected in SnipBoard's clipboard.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let entity = ClipSiriBridge.currentEntity()
        DebugLog.write("siri: intent asked for the selected tile (\(entity?.text.count ?? 0) characters)")
        return .result(value: entity?.text ?? "")
    }
}

struct SnipBoardShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddClipTileIntent(),
                    phrases: ["Add to \(.applicationName) clipboard", "Save this to \(.applicationName)"],
                    shortTitle: "Add to Clipboard", systemImageName: "doc.on.clipboard")
        AppShortcut(intent: GetSelectedClipTileIntent(),
                    phrases: ["Get the selected \(.applicationName) tile", "Read my \(.applicationName) tile"],
                    shortTitle: "Selected Tile", systemImageName: "text.quote")
    }
}

/// Keeps Siri's view of "what's on screen" in step with the clipboard's selected tile.
enum ClipSiriBridge {
    static let activityType = "io.github.curatedcoding.snipboard.clipboard-tile"
    private static var activity: NSUserActivity?
    private static var selectedID: UUID?

    /// The selected tile when the clipboard is open, otherwise the top text tile.
    static func currentEntity() -> ClipTileEntity? {
        if let id = selectedID, let e = ClipTileEntity.make(id) { return e }
        return ClipStore.shared.items.lazy.compactMap { ClipTileEntity.make($0.id) }.first
    }

    /// The clipboard opened or its selection moved: tell the system which tile is on screen.
    static func selectionChanged(_ id: UUID?, window: NSWindow?) {
        guard id != selectedID || activity == nil else { return }
        selectedID = id
        let a = activity ?? NSUserActivity(activityType: activityType)
        activity = a
        a.isEligibleForSearch = false
        a.isEligibleForHandoff = false
        if let id, let e = ClipTileEntity.make(id) {
            a.title = String(e.text.prefix(80))
            if #available(macOS 15.2, *) {
                a.appEntityIdentifier = EntityIdentifier(for: ClipTileEntity.self, identifier: id)
            }
        } else {
            a.title = "Clipboard"
        }
        window?.userActivity = a
        a.becomeCurrent()
    }

    /// The clipboard closed: nothing of SnipBoard's is on screen.
    static func clear(window: NSWindow?) {
        activity?.resignCurrent()
        window?.userActivity = nil
        activity = nil
        selectedID = nil
    }

    static func addTile(_ text: String, from source: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let snap = ClipSnapshot(items: [[.init(type: .string, data: Data(t.utf8))]])
        _ = ClipStore.shared.add(snap, sourceApp: Bundle.main.bundleIdentifier)
        DebugLog.write("siri: new tile from \(source) (\(t.count) characters)")
    }
}
