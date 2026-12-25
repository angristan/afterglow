import AfterglowCore
import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement

@MainActor @Observable
final class MacIntegration {
    static let shared = MacIntegration()
    private let session = Session.shared
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var monitor: Task<Void, Never>?
    private var trigger = FullscreenTrigger()
    var error: String?
    var shortcutEnabled: Bool { hotKey != nil }
    var loginStatus = SMAppService.mainApp.status
    private(set) var apps = UserDefaults.standard.dictionary(forKey: "fullscreenApps") as? [String: String] ?? [:]

    func start() {
        if UserDefaults.standard.bool(forKey: "globalShortcut") { setShortcut(true) }
        observeFullscreen()
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { self.error = error.localizedDescription }
        loginStatus = SMAppService.mainApp.status
    }

    func setShortcut(_ enabled: Bool) {
        if enabled, hotKey == nil {
            if handler == nil {
                var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
                let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                    var key = EventHotKeyID()
                    guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                          key.signature == 0x41474C57, key.id == 1 else { return OSStatus(eventNotHandledErr) }
                    Task { @MainActor in
                        do { try await Session.shared.command(.toggle) }
                        catch { NSSound.beep() }
                    }
                    return noErr
                }, 1, &type, nil, &handler)
                guard result == noErr else { error = "Couldn’t install the keyboard shortcut."; return }
            }
            let key = EventHotKeyID(signature: 0x41474C57, id: 1)
            let result = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey | cmdKey),
                                             key, GetApplicationEventTarget(), 0, &hotKey)
            guard result == noErr else { error = "⌃⌥⌘S is unavailable. Check your other keyboard shortcuts."; return }
        } else if !enabled, let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        UserDefaults.standard.set(enabled, forKey: "globalShortcut")
    }

    func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { continue }
            apps[id] = url.deletingPathExtension().lastPathComponent
        }
        updateApps()
    }

    func removeApp(_ id: String) {
        apps[id] = nil
        updateApps()
    }

    private func updateApps() {
        UserDefaults.standard.set(apps, forKey: "fullscreenApps")
        observeFullscreen()
    }

    private func observeFullscreen() {
        monitor?.cancel()
        guard !apps.isEmpty else { updateTrigger(nil); return }
        monitor = Task {
            while !Task.isCancelled {
                updateTrigger(fullscreenApp())
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(150))
            }
        }
    }

    private func fullscreenApp() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              apps[id] != nil, CGDisplayIsActive(session.display) != 0,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return nil }
        let display = CGDisplayBounds(session.display)
        for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
            if rect.insetBy(dx: -1, dy: -1).contains(display) && display.insetBy(dx: -1, dy: -1).contains(rect) {
                return id
            }
        }
        return nil
    }

    private func updateTrigger(_ id: String?) {
        let ready = session.canStartSync && !session.failed
        switch trigger.update(app: id, automatic: session.automatic, manual: session.activity == .sync, ready: ready) {
        case .start:
            session.automatic = true
            session.perform { try await self.session.start(preview: false) }
        case .stop: session.stop()
        case nil: break
        }
    }
}
