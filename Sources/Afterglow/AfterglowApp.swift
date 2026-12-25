import SwiftUI

@main
struct AfterglowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            Panel(session: delegate.session, showSetup: delegate.showSetup, showMain: delegate.showMain)
        } label: {
            let active = delegate.session.running || delegate.session.roomPreview
            Image(nsImage: active ? MenuIcon.glowing : MenuIcon.resting)
                .accessibilityLabel(active ? "Afterglow active" : "Afterglow")
        }.menuBarExtraStyle(.window)
        Settings {
            Preferences(session: delegate.session, mac: MacIntegration.shared)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session = Session.shared
    private var setupWindow: NSWindow?
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        session.reconnect(startSync: CommandLine.arguments.contains("--start-sync"))
        MacIntegration.shared.start()
        if !UserDefaults.standard.bool(forKey: "setupComplete") && session.address.isEmpty {
            showSetup()
        }
    }

    func showSetup() {
        if setupWindow == nil {
            guard !session.busy, !session.areaEditorOpen, session.manual == nil else { return }
            session.setupOpen = true
            setupWindow = makeWindow("Set Up Afterglow", SetupView(session: session) { [weak self] createArea in
                guard let self else { return }
                setupWindow?.close()
                if createArea {
                    showMain()
                    session.beginLayout(new: true)
                }
            })
        }
        focus(setupWindow)
    }

    func showMain() {
        if session.setupOpen { focus(setupWindow); return }
        if mainWindow == nil {
            mainWindow = makeWindow("Afterglow", MainWindow(session: session, showSetup: showSetup))
            session.preview.mainWindow = mainWindow
        }
        focus(mainWindow)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }

    private func makeWindow(_ title: String, _ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func focus(_ window: NSWindow?) {
        NSApp.activate()
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !(session.areaEditorOpen && session.busy)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === setupWindow {
            if session.busy { session.stop() }
            session.setupOpen = false
            setupWindow = nil
        } else if closing === mainWindow {
            session.preview.mainWindow = nil
            session.closeControls()
            session.endLayout()
            mainWindow = nil
        }
    }

    @objc private func sleeping() { session.stop() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session.busy else { return .terminateNow }
        Task {
            await session.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
