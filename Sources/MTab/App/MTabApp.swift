import AppKit
import MTabCore

@main
@MainActor
final class MTabAppDelegate: NSObject, NSApplicationDelegate {
    private let manager = TabGroupManager()
    private var statusItem: NSStatusItem?

    static func main() {
        let app = NSApplication.shared
        let delegate = MTabAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusBar()
        manager.start()

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await self?.manager.checkForUpdates(interactive: false)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !manager.hasAccessibilityPermission {
            manager.showPermissionWindow()
            return true
        }
        if manager.groups.isEmpty {
            _ = manager.createGroup()
        } else if let targetID = manager.lastFocusedGroupID,
                  let group = manager.groups.first(where: { $0.id == targetID }) {
            manager.focusGroup(group)
        } else if let first = manager.groups.first {
            manager.focusGroup(first)
        }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let newWin = NSMenuItem(title: "新建窗口 (⌥⌘N)", action: #selector(createNewGroup), keyEquivalent: "")
        newWin.target = self
        menu.addItem(newWin)

        if !manager.groups.isEmpty {
            menu.addItem(.separator())
            for group in manager.groups {
                let minTag = group.isMinimized ? " · 已最小化" : ""
                let item = NSMenuItem(
                    title: "\(group.name) (\(group.tabs.count)\(minTag))",
                    action: #selector(focusGroupMenuAction(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = group.id
                menu.addItem(item)
            }
        }
        return menu
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu(title: "MTab")
        appMenu.addItem(withTitle: "检查更新…", action: #selector(checkForUpdatesMenuAction), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 MTab", action: #selector(quitApp), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)

        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "新建标签组窗口", action: #selector(createNewGroup), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "并入当前窗口 (⌥⌘T)", action: #selector(captureActiveWindow), keyEquivalent: "")
        fileMenuItem.submenu = fileMenu

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        manager.shutdown()
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "rectangle.stack",
                accessibilityDescription: "MTab"
            )
            button.image?.isTemplate = true
        }
        item.menu = buildMenu()
        self.statusItem = item
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        return menu
    }
}

extension MTabAppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !manager.hasAccessibilityPermission {
            let perm = NSMenuItem(
                title: "⚠️ 未授予设备控制权限（点击授权）",
                action: #selector(openPermissions),
                keyEquivalent: ""
            )
            perm.target = self
            menu.addItem(perm)
            menu.addItem(.separator())
        }

        let newGroup = NSMenuItem(title: "新建标签组 (⌥⌘N)", action: #selector(createNewGroup), keyEquivalent: "")
        newGroup.target = self
        menu.addItem(newGroup)

        let capture = NSMenuItem(title: "并入当前窗口 (⌥⌘T)", action: #selector(captureActiveWindow), keyEquivalent: "")
        capture.target = self
        menu.addItem(capture)

        let recover = NSMenuItem(title: "找回角落隐藏窗口", action: #selector(recoverCornerWindows), keyEquivalent: "")
        recover.target = self
        menu.addItem(recover)

        if !manager.groups.isEmpty {
            menu.addItem(.separator())
            for group in manager.groups {
                let minTag = group.isMinimized ? " · 已最小化" : ""
                let title = "\(group.name) (\(group.tabs.count)\(minTag))"
                let item = NSMenuItem(title: title, action: #selector(focusGroupMenuAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = group.id
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let checkUpdate = NSMenuItem(
            title: manager.updateMenuTitle,
            action: #selector(checkForUpdatesMenuAction),
            keyEquivalent: ""
        )
        checkUpdate.target = self
        checkUpdate.isEnabled = !manager.isCheckingUpdate
        menu.addItem(checkUpdate)

        let quit = NSMenuItem(title: "退出 MTab", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openPermissions() {
        manager.showPermissionWindow()
    }

    @objc private func createNewGroup() {
        _ = manager.createGroup()
    }

    @objc private func captureActiveWindow() {
        manager.handleCaptureActiveWindowShortcut()
    }

    @objc private func recoverCornerWindows() {
        manager.recoverCornerParkedWindows()
    }

    @objc private func focusGroupMenuAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let group = manager.groups.first(where: { $0.id == id }) else { return }
        manager.focusGroup(group)
    }

    @objc private func checkForUpdatesMenuAction() {
        Task { [weak self] in
            await self?.manager.checkForUpdates(interactive: true)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
