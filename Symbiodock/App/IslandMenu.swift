import AppKit
import SymbiodockCore

/// The island's context menu, shown on a secondary click.
///
/// Symbiodock is an agent app without a Dock icon or a menu bar item,
/// so this menu is the only way to quit.
@MainActor
final class IslandMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let musicAccessItem: NSMenuItem
    private let localNetworkItem: NSMenuItem
    private let hooksWarningItem = NSMenuItem(
        title: "Hooks: settings file unreadable", action: nil, keyEquivalent: "")
    private let codexHooksHintItem = NSMenuItem(
        title: "Approve Symbiodock in Codex /hooks", action: nil, keyEquivalent: "")
    private let musicAccessSeparator = NSMenuItem.separator()
    private let launchAtLoginItem: NSMenuItem
    private let returnToNotchItem: NSMenuItem
    private let clearFilesItem: NSMenuItem
    private let firstTabItem = NSMenuItem(title: "First tab", action: nil, keyEquivalent: "")
    private var tabItems: [(tab: IslandTab, item: NSMenuItem)] = []

    /// Set by the app: the tab that is first now.
    var firstTab: () -> IslandTab = { TabOrder.default[0] }
    /// Set by the app: the user chose a tab to be first.
    var onChooseFirstTab: ((IslandTab) -> Void)?

    /// Set by the app: whether the shelf holds anything.
    var hasFiles: () -> Bool = { false }
    /// Set by the app: empties the shelf.
    var onClearFiles: (() -> Void)?

    /// Set by the app: puts the island back on the notch.
    var onReturnToNotch: (() -> Void)?
    /// Set by the app: whether the island is somewhere other than the notch.
    var canReturnToNotch: () -> Bool = { false }

    override init() {
        musicAccessItem = NSMenuItem(
            title: "Music access needed", action: #selector(openAutomationSettings), keyEquivalent: "")
        localNetworkItem = NSMenuItem(
            title: "Local Network access needed", action: #selector(openLocalNetworkSettings), keyEquivalent: "")
        launchAtLoginItem = NSMenuItem(
            title: "Launch at login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        returnToNotchItem = NSMenuItem(
            title: "Return to notch", action: #selector(returnToNotch), keyEquivalent: "")
        clearFilesItem = NSMenuItem(
            title: "Clear Files", action: #selector(clearFiles), keyEquivalent: "")
        super.init()

        menu.delegate = self
        // "Return to notch" is greyed out by hand while the island is already there.
        menu.autoenablesItems = false

        // Notes only: greyed out, nothing to click.
        hooksWarningItem.isEnabled = false
        menu.addItem(hooksWarningItem)
        codexHooksHintItem.isEnabled = false
        menu.addItem(codexHooksHintItem)
        localNetworkItem.target = self
        menu.addItem(localNetworkItem)
        musicAccessItem.target = self
        menu.addItem(musicAccessItem)
        menu.addItem(musicAccessSeparator)

        returnToNotchItem.target = self
        menu.addItem(returnToNotchItem)

        let tabMenu = NSMenu()
        for tab in TabOrder.reorderable {
            let item = NSMenuItem(
                title: tab.title, action: #selector(chooseFirstTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tab.rawValue
            tabMenu.addItem(item)
            tabItems.append((tab, item))
        }
        firstTabItem.submenu = tabMenu
        menu.addItem(firstTabItem)

        clearFilesItem.target = self
        menu.addItem(clearFilesItem)

        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit Symbiodock",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "")
        quit.target = NSApplication.shared
        menu.addItem(quit)
        setMusicAccessNeeded(false)
        setLocalNetworkAccessNeeded(false)
        setHooksWarning(false)
        setCodexHooksHint(false)
    }

    /// Shows the entry only while Automation consent for Music is missing.
    func setMusicAccessNeeded(_ needed: Bool) {
        musicAccessItem.isHidden = !needed
        updateNoticeSeparator()
    }

    /// Shows the entry only while a scan was kept back for want of the Local Network permission.
    func setLocalNetworkAccessNeeded(_ needed: Bool) {
        localNetworkItem.isHidden = !needed
        updateNoticeSeparator()
    }

    /// Shows the note while a Claude Code or Codex settings file was left untouched because
    /// it could not be read, parsed or written.
    func setHooksWarning(_ shown: Bool) {
        hooksWarningItem.isHidden = !shown
        updateNoticeSeparator()
    }

    /// Shows the one-time reminder that Codex wants a new hook approved in `/hooks`.
    func setCodexHooksHint(_ shown: Bool) {
        codexHooksHintItem.isHidden = !shown
        updateNoticeSeparator()
    }

    private func updateNoticeSeparator() {
        let notices = [hooksWarningItem, codexHooksHintItem, localNetworkItem, musicAccessItem]
        musicAccessSeparator.isHidden = notices.allSatisfy(\.isHidden)
    }

    /// The checkmark reflects the system's real status each time the menu opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        // A dash means it is registered but waiting for the user's approval in System Settings.
        launchAtLoginItem.state = LoginItem.isEnabled ? .on : (LoginItem.needsApproval ? .mixed : .off)
        returnToNotchItem.isEnabled = canReturnToNotch()
        clearFilesItem.isHidden = !hasFiles()
        let first = firstTab()
        for (tab, item) in tabItems { item.state = tab == first ? .on : .off }
    }

    @objc private func returnToNotch() {
        onReturnToNotch?()
    }

    @objc private func clearFiles() {
        onClearFiles?()
    }

    @objc private func chooseFirstTab(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tab = IslandTab(rawValue: raw)
        else { return }
        onChooseFirstTab?(tab)
    }

    @objc private func toggleLaunchAtLogin() {
        if LoginItem.needsApproval {
            // Registering again would do nothing; the switch is in System Settings.
            LoginItem.openSystemSettings()
            return
        }
        LoginItem.setEnabled(!LoginItem.isEnabled)
    }

    @objc private func openLocalNetworkSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
        else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openAutomationSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
