import AppKit
import AVFoundation
import IOKit.ps
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Preferences

/// Preferences can also be set for one run on the command line,
/// for example `LiveWallpaper -source scene:horizon -frameRate 60`.
enum Preferences {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: ["source": Source.scene(.aurora).stored, "frameRate": 30, "muted": true])
    }

    static var source: Source {
        get { defaults.string(forKey: "source").flatMap(Source.init(stored:)) ?? .scene(.aurora) }
        set { defaults.set(newValue.stored, forKey: "source") }
    }
    static var recentVideos: [URL] {
        get { (defaults.stringArray(forKey: "recentVideos") ?? []).map { URL(fileURLWithPath: $0) } }
        set { defaults.set(newValue.map(\.path), forKey: "recentVideos") }
    }
    static var frameRate: Int {
        get { max(1, defaults.integer(forKey: "frameRate")) }
        set { defaults.set(newValue, forKey: "frameRate") }
    }
    static var muted: Bool {
        get { defaults.bool(forKey: "muted") }
        set { defaults.set(newValue, forKey: "muted") }
    }
    static var pauseOnBattery: Bool {
        get { defaults.bool(forKey: "pauseOnBattery") }
        set { defaults.set(newValue, forKey: "pauseOnBattery") }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var renderer: SceneRenderer!
    private var windows: [WallpaperWindow] = []
    private var statusItem: NSStatusItem!

    private var showing = Preferences.source
    private var userPaused = false
    private var screensAsleep = false
    private var locked = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            renderer = try SceneRenderer()
        } catch {
            alert("Live Wallpaper can't start", error.localizedDescription)
            NSApp.terminate(nil)
            return
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles.tv", accessibilityDescription: "Live Wallpaper")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        // A video on a drive that isn't connected: show a scene, but keep the choice for next time.
        if case .video(let url) = showing, !FileManager.default.fileExists(atPath: url.path) {
            showing = .scene(.aurora)
        }
        rebuildWindows()
        observeSystem()
    }

    /// Videos opened with this app from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { chooseVideo(url) }
    }

    // MARK: Showing a wallpaper

    private func show(_ source: Source) {
        showing = source
        Preferences.source = source
        rebuildWindows()
    }

    private func rebuildWindows() {
        guard renderer != nil else { return }
        let old = windows
        do {
            windows = try NSScreen.screens.enumerated().map { index, screen in
                let view: WallpaperView
                switch showing {
                case .scene(let scene):
                    view = try SceneView(scene: scene, renderer: renderer, frameRate: Preferences.frameRate)
                case .video(let url):
                    // Each screen has its own player, so only the first one may make sound.
                    view = VideoView(url: url, muted: Preferences.muted || index > 0)
                }
                return WallpaperWindow(screen: screen, view: view)
            }
        } catch {
            alert("Can't show this wallpaper", error.localizedDescription)
            return
        }
        windows.forEach { $0.orderFront(nil) }
        updatePlayback()
        old.forEach { $0.tearDown() }
    }

    private func chooseVideo(_ url: URL) {
        Task { @MainActor in
            let playable = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
            guard playable else {
                Preferences.recentVideos.removeAll { $0 == url }
                alert("Can't play “\(url.lastPathComponent)”",
                      "The file is missing or in a format macOS can't play. MP4 and MOV files work best.")
                return
            }
            Preferences.recentVideos = Array(([url] + Preferences.recentVideos.filter { $0 != url }).prefix(5))
            show(.video(url))
        }
    }

    private func alert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: Saving power

    private var pauseReason: String? {
        if userPaused { return "Paused" }
        if screensAsleep || locked { return "Paused while the screen is off or locked" }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return "Paused in Low Power Mode" }
        if Preferences.pauseOnBattery && onBattery { return "Paused on battery" }
        return nil
    }

    private var onBattery: Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
    }

    private func updatePlayback() {
        let play = pauseReason == nil
        windows.forEach { $0.wantsPlayback = play }
    }

    private func observeSystem() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping (AppDelegate) -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                if let self { action(self) }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        on(.default, NSApplication.didChangeScreenParametersNotification) { $0.rebuildWindows() }
        on(.default, .NSProcessInfoPowerStateDidChange) { $0.updatePlayback() }
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true; $0.updatePlayback() }
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false; $0.updatePlayback() }
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true; $0.updatePlayback() }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false; $0.updatePlayback() }

        // Plugging in or unplugging the charger.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue().updatePlayback()
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    // MARK: Menu

    /// The menu is built again each time it opens, so it always matches the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        func add(_ title: String, to target: NSMenu? = nil, checked: Bool = false, key: String = "",
                 _ action: @escaping () -> Void) {
            let item = ActionItem(title: title, key: key, action: action)
            item.state = checked ? .on : .off
            (target ?? menu).addItem(item)
        }

        if let pauseReason {
            let item = NSMenuItem(title: pauseReason, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }

        for scene in Scene.allCases {
            add(scene.title, checked: showing == .scene(scene)) { [unowned self] in show(.scene(scene)) }
        }
        menu.addItem(.separator())

        for url in Preferences.recentVideos {
            add(url.lastPathComponent, checked: showing == .video(url)) { [unowned self] in chooseVideo(url) }
        }
        add("Choose Video…", key: "o") { [unowned self] in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.movie]
            panel.message = "Choose a video to use as your wallpaper"
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url { chooseVideo(url) }
        }
        add("Play Video Sound", checked: !Preferences.muted) { [unowned self] in
            Preferences.muted.toggle()
            if case .video = showing { rebuildWindows() }
        }
        menu.addItem(.separator())

        add(userPaused ? "Resume" : "Pause", key: "p") { [unowned self] in
            userPaused.toggle()
            updatePlayback()
        }
        let rates = NSMenu()
        for rate in [15, 30, 60] {
            add("\(rate) frames per second", to: rates, checked: Preferences.frameRate == rate) { [unowned self] in
                Preferences.frameRate = rate
                if case .scene = showing { rebuildWindows() }
            }
        }
        let rateItem = NSMenuItem(title: "Scene Frame Rate", action: nil, keyEquivalent: "")
        rateItem.submenu = rates
        menu.addItem(rateItem)
        add("Pause on Battery", checked: Preferences.pauseOnBattery) { [unowned self] in
            Preferences.pauseOnBattery.toggle()
            updatePlayback()
        }
        let login = SMAppService.mainApp
        add("Open at Login", checked: login.status == .enabled) { [unowned self] in
            do {
                if login.status == .enabled { try login.unregister() } else { try login.register() }
            } catch {
                alert("Can't change Open at Login", error.localizedDescription)
            }
        }
        menu.addItem(.separator())
        add("Quit Live Wallpaper", key: "q") { NSApp.terminate(nil) }
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(title: String, key: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(runAction), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func runAction() { run() }
}

// MARK: - Start

Preferences.registerDefaults()

if CommandLine.arguments.dropFirst().first == "--snapshot" {
    exit(runSnapshot(Array(CommandLine.arguments.dropFirst(2))))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
