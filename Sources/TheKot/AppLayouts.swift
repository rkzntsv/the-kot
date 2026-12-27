import AppKit

/// Picks the layout when an app comes to the front: the one pinned for it in the menu,
/// otherwise the one last used there ("Remember layout in apps").
@MainActor
final class AppLayouts {
    var onLayoutChanged: (() -> Void)?

    private let layouts = KeyboardLayouts()
    private let settings = Settings.shared
    private var activeAppID: String?

    func start() {
        activeAppID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let id = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.activated(id) }
        }
    }

    private func activated(_ id: String?) {
        guard let id else { return }
        // Our own windows (About) don't count, but the layout of the app being left is saved now:
        // coming back from them restores it as it was.
        if id == Bundle.main.bundleIdentifier {
            if let previous = activeAppID, let language = layouts.current?.language {
                settings.setLastLayout(language, for: previous)
            }
            return
        }
        // The layout is still the one used in the app being left.
        if let previous = activeAppID, previous != id, let language = layouts.current?.language {
            settings.setLastLayout(language, for: previous)
        }
        activeAppID = id
        let wanted = settings.pinnedLayout(for: id) ?? (settings.rememberLayoutInApps ? settings.lastLayout(for: id) : nil)
        guard let wanted, wanted != layouts.current?.language, let layout = layouts.layout(language: wanted) else { return }
        layout.select()
        onLayoutChanged?()
    }
}
