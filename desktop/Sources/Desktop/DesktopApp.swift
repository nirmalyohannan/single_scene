import AppKit
import SwiftUI

/// Lives in the menu bar. The Dock shows it only while its window is open.
@MainActor
public final class DesktopApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let runner: BridgeRunner
    private let place = MainView.Place()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var window: NSWindow?
    private var pulse: Timer?
    private var bright = true
    private var welcomed = false

    private static var shared: DesktopApp?

    public static func run() {
        let app = NSApplication.shared
        let program = Bundle.main.bundleURL.appending(path: "Contents/Helpers/scene_bridge")
        let delegate = DesktopApp(runner: BridgeRunner(program: program))
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    init(runner: BridgeRunner) {
        self.runner = runner
    }

    public func applicationDidFinishLaunching(_: Notification) {
        // A second copy would only fight over the port.
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .first(where: { $0 != .current })
        {
            other.activate()
            return NSApp.terminate(nil)
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = menu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        self.item = item
        popover.behavior = .transient
        let content = NSHostingController(
            rootView: MenuView(
                runner: runner,
                open: { [weak self] in self?.open($0) },
                quit: { NSApp.terminate(nil) },
            ),
        )
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        runner.onChange = { [weak self] in self?.update() }
        update()
        runner.start()
    }

    private func update() {
        draw()
        if runner.jobs.isEmpty {
            pulse?.invalidate()
            pulse = nil
        } else if pulse == nil {
            pulse = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { _ in
                MainActor.assumeIsolated { DesktopApp.shared?.beat() }
            }
        }
        // Without a phone there is something to do first.
        if !welcomed, runner.state == .running {
            welcomed = true
            if runner.status?.devices.isEmpty ?? false { open(.phones) }
        }
    }

    private func beat() {
        bright.toggle()
        draw()
    }

    private func draw() {
        guard let button = item?.button else { return }
        let working = !runner.jobs.isEmpty
        let reached = !runner.connected.isEmpty || working
        button.image = MenuIcon.image(filled: working && !bright ? 0.25 : 1, strength: reached ? 1 : 0.5)
        button.toolTip = "Single Scene: \(runner.headline)"
        button.setAccessibilityLabel("Single Scene, \(runner.headline)")
    }

    @objc private func togglePopover() {
        guard let button = item?.button else { return }
        if popover.isShown { return popover.performClose(nil) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func open(_ page: MainView.Page) {
        popover.performClose(nil)
        place.page = page
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false,
            )
            window.title = "Single Scene"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: MainView(runner: runner, place: place))
            window.setContentSize(NSSize(width: 780, height: 600))
            window.center()
            window.setFrameAutosaveName("main")
            window.delegate = self
            // Comes to the user, also next to a full-screen app.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        show()
        // While the app enters the Dock, macOS moves its window to another
        // desktop space if a full-screen app is in front. So it is fetched.
        Task {
            for _ in 0 ..< 8 {
                try? await Task.sleep(for: .milliseconds(150))
                guard let window, window.isVisible else { return }
                if !window.isOnActiveSpace {
                    window.orderOut(nil)
                    show()
                }
            }
        }
    }

    private func show() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    /// Opened again from Finder or the Dock.
    public func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        open(place.page)
        return true
    }

    public func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard !runner.jobs.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "An AI is still working"
        alert.informativeText = "Quitting stops it. The edits it has made stay in the project."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    public func applicationWillTerminate(_: Notification) {
        runner.stop()
    }

    /// Gives the usual shortcuts, such as for copying and closing.
    private func menu() -> NSMenu {
        func submenu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = menu
            return item
        }
        let main = NSMenu()
        main.addItem(submenu("Single Scene", [
            ("Hide Single Scene", #selector(NSApplication.hide(_:)), "h"),
            ("Quit Single Scene", #selector(NSApplication.terminate(_:)), "q"),
        ]))
        main.addItem(submenu("Edit", [
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]))
        main.addItem(submenu("Window", [
            ("Close", #selector(NSWindow.performClose(_:)), "w"),
            ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ]))
        return main
    }
}
