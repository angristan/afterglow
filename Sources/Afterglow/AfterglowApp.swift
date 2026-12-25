import SwiftUI

@main
struct AfterglowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            Panel(session: delegate.session, showSetup: delegate.showSetup)
        } label: {
            let active = delegate.session.running
            Image(nsImage: active ? MenuIcon.glowing : MenuIcon.resting)
                .accessibilityLabel(active ? "Afterglow active" : "Afterglow")
        }.menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session = Session()
    private var setupWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
        session.reconnect()
        if !UserDefaults.standard.bool(forKey: "setupComplete") && session.address.isEmpty {
            showSetup()
        }
    }

    func showSetup() {
        if setupWindow == nil {
            let view = SetupView(session: session) { [weak self] in self?.setupWindow?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.title = "Set Up Afterglow"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            setupWindow = window
        }
        session.setupOpen = true
        NSApp.activate()
        setupWindow?.deminiaturize(nil)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if session.busy { session.stop() }
        session.setupOpen = false
        setupWindow = nil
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
