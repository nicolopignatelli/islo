import AppKit
import MetalKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var resources: RenderResources!
    /// One scene per display islo draws on.
    private var scenes: [CGDirectDisplayID: DisplayScene] = [:]
    /// The last icon positions Finder gave, in its own coordinates.
    private var icons: [CGPoint] = []
    private var displaysItem: NSMenuItem!
    private var watcher: IconWatcher?
    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private var pauseItem: NSMenuItem!
    private var loginItem: NSMenuItem?
    private var userPaused = false
    private var mouseMonitor: Any?
    private var folderSource: DispatchSourceFileSystemObject?
    private var themeItems: [NSMenuItem] = []
    private lazy var currentTheme = startTheme
    private var startTheme: Theme = {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--theme"), i + 1 < args.count, let theme = Theme(name: args[i + 1]) { return theme }
        return Theme.saved
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !NSScreen.screens.isEmpty, let device = MTLCreateSystemDefaultDevice() else {
            FileHandle.standardError.write("islo: no screen or no Metal device\n".data(using: .utf8)!)
            NSApp.terminate(nil)
            return
        }

        // Review harness: paint the fixed layouts to files and quit.
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--hour"), i + 1 < arguments.count, let hour = Double(arguments[i + 1]) {
            // Look at a fixed hour of the day instead of the clock.
            Daylight.fixedHour = hour
        }
        if let i = arguments.firstIndex(of: "--atlas"), i + 1 < arguments.count {
            // Review harness: write the sprite sheet to a file and quit.
            exit(Atlas.draw().map { Harness.write($0, to: URL(fileURLWithPath: arguments[i + 1])) } == true ? 0 : 1)
        }
        if let i = arguments.firstIndex(of: "--contact-sheet"), i + 1 < arguments.count {
            let model = IslandModel()
            guard let renderer = Renderer(device: device, model: model, theme: startTheme) else { exit(1) }
            let directory = URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
            let themes = arguments.contains("--theme") ? [startTheme] : Theme.allCases
            let ok = themes.allSatisfy { Harness.run(directory: directory, theme: $0, renderer: renderer, model: model) }
            exit(ok ? 0 : 1)
        }
        if let i = arguments.firstIndex(of: "--frames"), i + 1 < arguments.count {
            let model = IslandModel()
            guard let renderer = Renderer(device: device, model: model, theme: startTheme) else { exit(1) }
            let directory = URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
            let themes = arguments.contains("--theme") ? [startTheme] : Theme.allCases
            let ok = themes.allSatisfy { Harness.frames(directory: directory, theme: $0, renderer: renderer, model: model) }
            exit(ok ? 0 : 1)
        }
        if arguments.contains("--benchmark") {
            let model = IslandModel()
            guard let renderer = Renderer(device: device, model: model, theme: startTheme) else { exit(1) }
            let themes = arguments.contains("--theme") ? [startTheme] : Theme.allCases
            let ok = themes.allSatisfy { Harness.benchmark(theme: $0, renderer: renderer, model: model) }
            exit(ok ? 0 : 1)
        }

        guard let resources = RenderResources(device: device) else {
            FileHandle.standardError.write("islo: could not set up the renderer\n".data(using: .utf8)!)
            NSApp.terminate(nil)
            return
        }
        self.resources = resources

        setUpMenu()
        syncScenes()
        guard !scenes.isEmpty else {
            FileHandle.standardError.write("islo: could not set up the renderer\n".data(using: .utf8)!)
            NSApp.terminate(nil)
            return
        }

        watcher = IconWatcher { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let points):
                self.icons = points
                self.distributeIcons()
                self.statusLine.title = "\(points.count) icons on the desktop"
                if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count,
                   let scene = NSScreen.screens.first.flatMap({ self.scenes[$0.displayID] }) ?? self.scenes.values.first {
                    let image = scene.renderer.renderImage(pointSize: scene.view.bounds.size, scale: 2)
                    let ok = image.map { Harness.write($0, to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) } ?? false
                    exit(ok ? 0 : 1)
                }
            case .failure(let error):
                self.statusLine.title = error.message
            }
        }
        watcher?.start()

        // Icons move when a drag ends or the Desktop folder changes: ask then.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
            self?.watcher?.poke()
        }
        let desktop = open(FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0].path, O_EVTONLY)
        if desktop >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: desktop, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in self?.watcher?.poke() }
            source.setCancelHandler { close(desktop) }
            source.resume()
            folderSource = source
        }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(visibilityChanged),
                           name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "water.waves", accessibilityDescription: "islo") {
            statusItem.button?.image = image
        } else {
            statusItem.button?.title = "islo"
        }
        let menu = NSMenu()
        statusLine = NSMenuItem(title: "Reading the desktop…", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        for theme in Theme.allCases {
            let item = NSMenuItem(title: theme.title, action: #selector(chooseTheme(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(theme.rawValue)
            item.state = theme == startTheme ? .on : .off
            themeItems.append(item)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        // Filled in each time the menu opens, from the displays connected then.
        displaysItem = NSMenuItem(title: "Show On", action: nil, keyEquivalent: "")
        displaysItem.submenu = NSMenu()
        menu.addItem(displaysItem)
        pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        // Login items belong to an app bundle; the bare binary has none to offer.
        if Bundle.main.bundleIdentifier != nil {
            let item = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            loginItem = item
        }
        menu.delegate = self
        menu.addItem(NSMenuItem(title: "Quit islo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func applyActivity() {
        var anyActive = false
        for scene in scenes.values {
            let active = scene.isVisible && !userPaused
            scene.view.isPaused = !active
            anyActive = anyActive || active
        }
        watcher?.isActive = anyActive
    }

    // MARK: Displays

    /// Displays switched off in the menu, by name, so a display that is
    /// plugged in for the first time gets the wallpaper.
    private static let hiddenDisplaysKey = "hiddenDisplays"
    private var hiddenDisplays: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.hiddenDisplaysKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.hiddenDisplaysKey) }
    }

    /// The displays to draw on: every connected one not switched off, or the
    /// main display if that leaves none.
    private var chosenScreens: [NSScreen] {
        let hidden = hiddenDisplays
        let shown = NSScreen.screens.filter { !hidden.contains($0.localizedName) }
        return shown.isEmpty ? Array(NSScreen.screens.prefix(1)) : shown
    }

    /// Opens a scene on each chosen display, closes the rest, and follows
    /// displays that moved or changed resolution.
    private func syncScenes() {
        let screens = chosenScreens
        let wanted = Set(screens.map(\.displayID))
        for (id, scene) in scenes where !wanted.contains(id) {
            scene.close()
            scenes[id] = nil
        }
        for screen in screens {
            if let scene = scenes[screen.displayID] {
                scene.place(on: screen)
            } else if let scene = DisplayScene(screen: screen, resources: resources, theme: currentTheme) {
                scenes[screen.displayID] = scene
            }
        }
        distributeIcons()
        applyActivity()
    }

    private func distributeIcons() {
        // Finder measures from the top-left of the main display, the one with the menu bar.
        guard let main = NSScreen.screens.first else { return }
        for scene in scenes.values {
            scene.showIcons(icons, mainDisplayHeight: main.frame.maxY)
        }
    }

    private func rebuildDisplaysMenu() {
        guard let submenu = displaysItem.submenu else { return }
        submenu.removeAllItems()
        let screens = NSScreen.screens
        let shown = Set(scenes.keys)
        for screen in screens {
            let item = NSMenuItem(title: screen.localizedName, action: #selector(toggleDisplay(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = screen.localizedName
            let on = shown.contains(screen.displayID)
            item.state = on ? .on : .off
            // Keep at least one display: switching all off is what Pause is for.
            if on && shown.count == 1 { item.action = nil }
            submenu.addItem(item)
        }
        displaysItem.isHidden = screens.count < 2
    }

    @objc private func toggleDisplay(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        var hidden = hiddenDisplays
        if sender.state == .on { hidden.insert(name) } else { hidden.remove(name) }
        hiddenDisplays = hidden
        syncScenes()
    }

    @objc private func chooseTheme(_ sender: NSMenuItem) {
        guard let theme = Theme(rawValue: Int32(sender.tag)) else { return }
        currentTheme = theme
        for scene in scenes.values { scene.renderer.theme = theme }
        theme.save()
        for item in themeItems { item.state = item === sender ? .on : .off }
    }

    @objc private func togglePause() {
        userPaused.toggle()
        pauseItem.title = userPaused ? "Resume" : "Pause"
        applyActivity()
    }

    /// The setting can also be changed in System Settings, so the tick is
    /// read afresh each time the menu opens.
    func menuWillOpen(_ menu: NSMenu) {
        rebuildDisplaysMenu()
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
                // Registered, but switched off by the user in System Settings: only they can turn it back on.
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "islo could not change its login setting"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func visibilityChanged() {
        applyActivity()
    }

    @objc private func screensChanged() {
        guard !NSScreen.screens.isEmpty else { return }
        syncScenes()
        // Finder may have moved icons off a display that went away.
        watcher?.poke()
    }
}
