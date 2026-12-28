import AppKit
import SwiftUI

extension Sharing {
    static let shared = forApp()

    /// Made with the keys `build.sh` put in the app.
    private static func forApp() -> Sharing {
        func key(_ name: String) -> String? {
            (Bundle.main.object(forInfoDictionaryKey: name) as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        var clients = [
            key("WavesnapDropboxKey").map { CloudClient(service: .dropbox, key: $0) },
            key("WavesnapGoogleClientID").map {
                CloudClient(service: .googleDrive, key: $0, secret: key("WavesnapGoogleClientSecret"))
            },
        ].compactMap { $0 }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wavesnap", isDirectory: true)
        #if PRETEND_CLOUD
        // A trial build for looking at sharing: a pretend service on this Mac, nothing kept.
        let here = "http://127.0.0.1:47900"
        clients = CloudService.allCases.map {
            CloudClient(service: $0, key: "pretend", hosts: .init(dropboxPage: here, dropboxAPI: here, dropboxContent: here,
                                                                  googlePage: here, googleToken: here, googleAPI: here))
        }
        return Sharing(clients: clients, store: MemoryStore(), defaults: UserDefaults(suiteName: "wavesnap-pretend")!,
                       file: FileManager.default.temporaryDirectory.appendingPathComponent("wavesnap-pretend.json")) { page in
            Task { _ = try? await URLSession.shared.data(from: page) }
        }
        #else
        return Sharing(clients: clients, store: KeychainStore(), defaults: .standard,
                       file: folder.appendingPathComponent("links.json")) { NSWorkspace.shared.open($0) }
        #endif
    }
}

/// One line of a Share menu. The same lines are shown by the editor's Share tab, a screenshot in
/// the history, and the menu bar.
struct ShareChoice: Identifiable {
    let title: String
    var symbol: String?
    var image: NSImage?
    let action: @MainActor () -> Void

    var id: String { title }

    @MainActor var icon: NSImage? {
        if let image { return image }
        return symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }
}

@MainActor
enum ShareMenu {
    /// What can be done with a picture, in groups. `entry` nil means the picture in the editor.
    static func groups(for entry: History.Entry?) -> [[ShareChoice]] {
        let model = AppModel.shared, sharing = Sharing.shared
        var links = sharing.offered.map { service in
            // An account that isn't connected yet asks to be, so the line ends in dots.
            ShareChoice(title: sharing.isConnected(service) ? "Copy \(service.name) Link" : "Share a Link with \(service.name)…",
                        symbol: "link") { model.shareLink(entry, on: service) }
        }
        if let id = entry?.id ?? model.openEntryID, sharing.isShared(id) {
            links.append(ShareChoice(title: "Stop Sharing Link", symbol: "xmark.circle") { model.stopSharing(id) })
        }
        let ways: [(NSSharingService.Name, String)] = [
            (.sendViaAirDrop, "AirDrop"), (.composeMessage, "Messages"), (.composeEmail, "Mail"),
        ]
        let direct = ways.compactMap { name, title -> ShareChoice? in
            guard let service = NSSharingService(named: name) else { return nil }
            let icon = service.image.copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            return ShareChoice(title: title, image: icon) { model.send(entry, with: service) }
        }
        return [links, direct].filter { !$0.isEmpty }
    }

    static func menu(for entry: History.Entry?) -> NSMenu {
        let menu = NSMenu()
        for (index, group) in groups(for: entry).enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for choice in group {
                let item = ActionItem(choice.title) { choice.action() }
                item.image = choice.icon
                menu.addItem(item)
            }
        }
        return menu
    }
}

/// The same choices inside a SwiftUI menu.
struct ShareChoices: View {
    let entry: History.Entry?

    var body: some View {
        let groups = ShareMenu.groups(for: entry)
        ForEach(groups.indices, id: \.self) { index in
            if index > 0 { Divider() }
            ForEach(groups[index]) { choice in
                Button(action: choice.action) {
                    Label { Text(choice.title) } icon: {
                        if let symbol = choice.symbol { Image(systemName: symbol) }
                        else if let image = choice.image { Image(nsImage: image) }
                    }
                }
            }
        }
    }
}

/// Marks where a button is, so that a menu can open right under it.
struct MenuAnchor: NSViewRepresentable {
    final class Place {
        weak var view: NSView?

        @MainActor func open(_ menu: NSMenu) {
            guard let view else { return }
            let below = view.isFlipped ? view.bounds.maxY + 6 : view.bounds.minY - 6
            menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: below), in: view)
        }
    }

    let place: Place

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        place.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { place.view = view }
}
