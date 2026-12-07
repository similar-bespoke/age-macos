import AppKit
import Darwin

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private weak var mainVC: MainViewController?

    static func main() {
        // Ignore SIGPIPE process-wide so writing to a pipe whose child exited early
        // returns EPIPE instead of terminating the app (AGEMAC-004).
        signal(SIGPIPE, SIG_IGN)

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Clean up any stale hidden staging files left behind by a prior crash or force-quit (SALV-002).
        AgeRunner.cleanupStaleStagedFiles()

        let vc = MainViewController()
        self.mainVC = vc

        setupMainMenu()

        let window = NSWindow(contentViewController: vc)
        window.title = "SalvAge"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .aqua)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isMovableByWindowBackground = false
        window.isRestorable = false
        // Exclude SalvAge window contents from screen capture and screen sharing (SALV-005).
        window.sharingType = .none
        window.backgroundColor = NordicTheme.workspaceBg
        window.setContentSize(NSSize(width: 830, height: 780))
        window.minSize = NSSize(width: 750, height: 700)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainVC?.clearDecryptedPreview()
        mainVC?.clearEncryptText()
        mainVC?.clearGeneratedMnemonicDisplay(clearFieldsToo: true)
        mainVC?.clearClipboardIfUnchanged()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - Standard macOS Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu ("SalvAge")
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "SalvAge")
        appMenuItem.submenu = appMenu

        appMenu.addItem(
            withTitle: "About SalvAge",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        let updateItem = NSMenuItem(
            title: "Check for age Updates…",
            action: #selector(checkForUpdatesFromMenu),
            keyEquivalent: "u"
        )
        updateItem.target = self
        appMenu.addItem(updateItem)
        appMenu.addItem(.separator())

        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(servicesItem)
        appMenu.addItem(.separator())

        appMenu.addItem(
            withTitle: "Hide SalvAge",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]

        appMenu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())

        appMenu.addItem(
            withTitle: "Quit SalvAge",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu

        let encNavItem = NSMenuItem(title: "Encrypt View", action: #selector(showEncryptTab), keyEquivalent: "1")
        encNavItem.target = self
        fileMenu.addItem(encNavItem)

        let decNavItem = NSMenuItem(title: "Decrypt View", action: #selector(showDecryptTab), keyEquivalent: "2")
        decNavItem.target = self
        fileMenu.addItem(decNavItem)

        let keyNavItem = NSMenuItem(title: "Keychain View", action: #selector(showKeychainTab), keyEquivalent: "3")
        keyNavItem.target = self
        fileMenu.addItem(keyNavItem)

        fileMenu.addItem(.separator())

        let wipeItem = NSMenuItem(title: "Wipe RAM Buffers", action: #selector(wipeBuffersFromMenu), keyEquivalent: "K")
        wipeItem.keyEquivalentModifierMask = [.command, .shift]
        wipeItem.target = self
        fileMenu.addItem(wipeItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(
            withTitle: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )

        // 3. Edit Menu (Responder-chain actions enable Cmd+X/C/V/A in all text & password fields)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu

        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // 4. Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "Zoom",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowMenu.addItem(.separator())
        windowMenu.addItem(
            withTitle: "Bring All to Front",
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )

        // 5. Help Menu
        let helpMenuItem = NSMenuItem()
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: "Help")
        helpMenuItem.submenu = helpMenu
        NSApp.helpMenu = helpMenu

        let docsItem = NSMenuItem(title: "age Documentation on GitHub", action: #selector(openAgeDocs), keyEquivalent: "")
        docsItem.target = self
        helpMenu.addItem(docsItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func showEncryptTab() { mainVC?.navigateToPage(0) }
    @objc private func showDecryptTab() { mainVC?.navigateToPage(1) }
    @objc private func showKeychainTab() { mainVC?.navigateToPage(2) }
    @objc private func checkForUpdatesFromMenu() { mainVC?.checkForAgeUpdatesInteractive() }

    @objc private func wipeBuffersFromMenu() {
        mainVC?.clearDecryptedPreview()
        mainVC?.clearEncryptText()
        mainVC?.clearGeneratedMnemonicDisplay(clearFieldsToo: true)
    }

    @objc private func openAgeDocs() {
        if let url = URL(string: "https://github.com/FiloSottile/age") {
            NSWorkspace.shared.open(url)
        }
    }
}
