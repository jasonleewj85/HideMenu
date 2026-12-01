import AppKit
import CShim
import ServiceManagement

// Menu bar item hider, modelled on Hidden Bar (https://github.com/consolelabs/hidden, MIT).
//
// macOS <= 26: "separator" mode. Items left of the separator are hidden by inflating its length.
// macOS 27+:   "native" mode. macOS ejects inflated status items, so we ask the (private)
//              MenuBarClientCore framework to show only an allow-list of apps; apps ticked in
//              the "Hide these apps" menu are left off the list. The restriction is dropped
//              by macOS automatically when this process exits.

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let separatorItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let defaults = UserDefaults.standard
    private let useNative = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

    private var autoHideTimer: Timer?
    private var assertion: Any?
    private var generation = 0
    private var lastError: String?

    private var isCollapsed = false

    private var autoHideSeconds: Double {
        get { defaults.object(forKey: "autoHide") as? Double ?? 10 }
        set { defaults.set(newValue, forKey: "autoHide") }
    }

    private var hiddenBundles: Set<String> {
        get { Set(defaults.stringArray(forKey: "hiddenBundles") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "hiddenBundles") }
    }

    // Menu choices override the position-based result.
    private var shownBundles: Set<String> {
        get { Set(defaults.stringArray(forKey: "shownBundles") ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: "shownBundles") }
    }

    private var effectiveHidden: Set<String> {
        hiddenBundles.subtracting(shownBundles)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(toggleClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        toggleItem.autosaveName = "HideMenu.toggle"
        if useNative {
            separatorItem.isVisible = false
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(appsChanged),
                name: NSWorkspace.didLaunchApplicationNotification, object: nil)
            if !AXIsProcessTrusted() {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
        } else {
            separatorItem.autosaveName = "HideMenu.separator"
            separatorItem.button?.alphaValue = 0.5
            setSeparatorDot(true)
        }
        setCollapsed(false)
        startWatching()
    }

    func applicationWillTerminate(_ notification: Notification) {
        release()
    }

    // Drawn rather than typed so the dot is exactly centred vertically in the bar.
    private func setSeparatorDot(_ show: Bool) {
        guard show else {
            separatorItem.button?.image = nil
            return
        }
        let image = NSImage(size: NSSize(width: 14, height: 18), flipped: false) { rect in
            let d: CGFloat = 6
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: (rect.width - d) / 2, y: (rect.height - d) / 2, width: d, height: d)).fill()
            return true
        }
        image.isTemplate = true
        separatorItem.button?.attributedTitle = NSAttributedString(string: "")
        separatorItem.button?.image = image
    }

    // MARK: Reveal on icon update

    // Seconds to show the bar when a hidden app's icon changes; 0 = off.
    private var revealSeconds: Double {
        get { defaults.object(forKey: "revealSeconds") as? Double ?? 5 }
        set { defaults.set(newValue, forKey: "revealSeconds") }
    }

    private var baseline: [String: String] = [:]
    private var watchTimer: Timer?

    private func startWatching() {
        watchTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkForUpdates()
        }
    }

    // Icons expose no change notification, so compare the status items' accessibility
    // title / description / help / value between polls. Apps that only change the image
    // without touching those attributes cannot be detected.
    private func checkForUpdates() {
        guard useNative, isCollapsed, revealSeconds > 0, AXIsProcessTrusted() else { return }
        let hidden = effectiveHidden
        var changed = false
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, hidden.contains(id) else { continue }
            let sig = Self.statusItemSignature(pid: app.processIdentifier)
            if let old = baseline[id], old != sig { changed = true }
            baseline[id] = sig
        }
        if changed { setCollapsed(false, hideAfter: revealSeconds) }
    }

    private static func statusItemSignature(pid: pid_t) -> String {
        let element = AXUIElementCreateApplication(pid)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &bar) == .success,
              let bar else { return "" }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return "" }
        let attrs = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute]
        return items.map { item in
            attrs.map { attr -> String in
                var v: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, attr as CFString, &v) == .success, let v else { return "" }
                return "\(v)"
            }.joined(separator: "|")
        }.joined(separator: "\n")
    }

    @objc private func setReveal(_ sender: NSMenuItem) {
        revealSeconds = sender.representedObject as? Double ?? 0
    }

    // MARK: State

    private func setCollapsed(_ collapsed: Bool, hideAfter: Double? = nil) {
        isCollapsed = collapsed
        baseline.removeAll()
        if useNative {
            if collapsed {
                applyNativeHold()
            } else {
                release()
            }
        } else {
            separatorItem.length = collapsed ? 10_000 : 20
            setSeparatorDot(!collapsed)
        }
        updateIcon()

        autoHideTimer?.invalidate()
        let delay = hideAfter ?? autoHideSeconds
        if !collapsed, delay > 0 {
            autoHideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.setCollapsed(true)
            }
        }
    }

    // MARK: Native engine (macOS 27+)

    private func applyNativeHold() {
        guard HBNativeVisibilityIsAvailable() else {
            lastError = "Native menu bar API unavailable on this macOS"
            return
        }
        var allowed = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        allowed.subtract(effectiveHidden)
        if let own = Bundle.main.bundleIdentifier { allowed.insert(own) }

        generation += 1
        let mine = generation
        HBNativeVisibilityActivate(Array(0..<64).map { NSNumber(value: $0) }, allowed.sorted()) { [weak self] handle, error in
            guard let self else { return }
            if let handle {
                if mine == self.generation, self.isCollapsed {
                    let old = self.assertion
                    self.assertion = handle
                    if let old { HBNativeVisibilityInvalidate(old) }
                    self.lastError = nil
                } else {
                    HBNativeVisibilityInvalidate(handle)
                }
            } else if let error {
                self.lastError = error.localizedDescription
                NSLog("HideMenu: \(error.localizedDescription)")
            }
        }
    }

    // Per-app hiding is chosen from the menu lists, so the separator is only used on macOS <= 26.
    private static func statusItemMidXs(pid: pid_t) -> [CGFloat] {
        let element = AXUIElementCreateApplication(pid)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &bar) == .success,
              let bar else { return [] }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return [] }
        return items.compactMap { item in
            var pos: CFTypeRef?, size: CFTypeRef?
            var p = CGPoint.zero, s = CGSize.zero
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &pos) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &size) == .success,
                  AXValueGetValue(pos as! AXValue, .cgPoint, &p),
                  AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
            return p.x + s.width / 2
        }
    }

    private func release() {
        generation += 1
        if let old = assertion { HBNativeVisibilityInvalidate(old) }
        assertion = nil
    }

    @objc private func appsChanged() {
        // Newly launched apps are not on the allow-list, so refresh it while collapsed.
        if isCollapsed { applyNativeHold() }
    }

    // MARK: UI

    // (name, symbol when collapsed, symbol when expanded)
    private static let iconStyles: [(name: String, collapsed: String, expanded: String)] = [
        ("Chevron", "chevron.left", "chevron.right"),
        ("Double chevron", "chevron.left.2", "chevron.right.2"),
        ("Arrow", "arrow.left", "arrow.right"),
        ("Arrow circle", "arrow.left.circle", "arrow.right.circle"),
        ("Arrow circle filled", "arrow.left.circle.fill", "arrow.right.circle.fill"),
        ("Arrow square", "arrow.left.square", "arrow.right.square"),
        ("Chevron square", "chevron.left.square", "chevron.right.square"),
        ("Arrow to edge", "arrow.left.to.line", "arrow.right.to.line"),
        ("Block arrow", "arrowshape.left", "arrowshape.right"),
        ("Block arrow filled", "arrowshape.left.fill", "arrowshape.right.fill"),
        ("Block arrow circle", "arrowshape.left.circle", "arrowshape.right.circle"),
        ("Triangle outline", "arrowtriangle.left", "arrowtriangle.right"),
        ("Swap", "arrow.left.arrow.right", "arrow.left.arrow.right"),
        ("Expand / Shrink", "arrow.up.left.and.arrow.down.right", "arrow.down.right.and.arrow.up.left"),
        ("Dots", "ellipsis.circle", "ellipsis.circle.fill"),
        ("Eye", "eye.slash", "eye"),
        ("Lock", "lock", "lock.open"),
        ("Circle", "circle", "circle.fill"),
        ("Menu bar", "menubar.rectangle", "menubar.dock.rectangle"),
        ("Chevron circle", "chevron.left.circle", "chevron.right.circle"),
        ("Eye circle", "eye.slash.circle", "eye.circle"),
        ("Plus / Minus", "plus.circle", "minus.circle"),
        ("Triangle", "arrowtriangle.left.fill", "arrowtriangle.right.fill"),
        ("Up / Down", "chevron.down", "chevron.up"),
        ("Lines", "line.3.horizontal", "line.3.horizontal.decrease"),
        ("Sidebar", "sidebar.leading", "sidebar.trailing"),
        ("Grid", "square.grid.2x2", "square.grid.2x2.fill"),
        ("Tray", "tray", "tray.full"),
        ("Square", "square", "square.fill"),
        ("Star", "star", "star.fill"),
        ("Bolt", "bolt", "bolt.fill"),
        ("Moon", "moon", "moon.fill"),
        ("Sparkles", "sparkles", "sparkles"),
    ]

    private var iconStyle: Int {
        get { min(max(defaults.integer(forKey: "iconStyle"), 0), Self.iconStyles.count - 1) }
        set { defaults.set(newValue, forKey: "iconStyle") }
    }

    private func updateIcon() {
        let style = Self.iconStyles[iconStyle]
        let symbol = isCollapsed ? style.collapsed : style.expanded
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Toggle menu bar items")
            ?? NSImage(systemSymbolName: "chevron.left", accessibilityDescription: nil)
        toggleItem.button?.image = image
    }

    @objc private func setIcon(_ sender: NSMenuItem) {
        iconStyle = sender.tag
        updateIcon()
    }

    @objc private func toggleClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            setCollapsed(!isCollapsed)
        }
    }

    private func showMenu() {
        let menu = NSMenu()

        if useNative {
            let me = Bundle.main.bundleIdentifier
            let trusted = AXIsProcessTrusted()
            let hidden = effectiveHidden
            var seen = Set<String>()
            var hiddenApps: [(String, String, NSImage?)] = []
            var shownApps: [(String, String, NSImage?)] = []
            let running = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy != .prohibited && $0.bundleIdentifier != nil && $0.bundleIdentifier != me }
                .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            for app in running {
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { continue }
                let isHidden = hidden.contains(id)
                // Only list apps that really have a menu bar icon. While collapsed, hidden apps
                // may not answer, so they are kept to let the user show them again.
                if trusted, !(isHidden && isCollapsed), Self.statusItemMidXs(pid: app.processIdentifier).isEmpty { continue }
                let entry = (app.localizedName ?? id, id, app.icon)
                if isHidden { hiddenApps.append(entry) } else { shownApps.append(entry) }
            }
            for id in hidden.subtracting(seen).sorted() { hiddenApps.append((id, id, nil)) }

            if trusted {
                menu.addItem(appsMenuItem(title: "Hidden apps (\(hiddenApps.count)) — click to show",
                                          apps: hiddenApps, action: #selector(showApp(_:))))
                menu.addItem(appsMenuItem(title: "Shown apps (\(shownApps.count)) — click to hide",
                                          apps: shownApps, action: #selector(hideApp(_:))))
            } else {
                menu.addItem(withTitle: "Can't see menu bar icons yet", action: nil, keyEquivalent: "")
            }
            let access = NSMenuItem(title: trusted ? "Accessibility: On ✓" : "Accessibility: Off — click to open Settings",
                                    action: #selector(checkAccessibility), keyEquivalent: "")
            access.target = self
            menu.addItem(access)
            if !Self.isInApplicationsFolder {
                menu.addItem(withTitle: "⚠︎ Move HideMenu to /Applications for hiding to work", action: nil, keyEquivalent: "")
            }
            if let lastError {
                menu.addItem(withTitle: "⚠︎ \(lastError)", action: nil, keyEquivalent: "")
            }
        }

        let auto = NSMenuItem(title: "Auto-hide", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, secs) in [("Off", 0.0), ("5 seconds", 5), ("10 seconds", 10), ("30 seconds", 30), ("60 seconds", 60)] {
            let item = NSMenuItem(title: title, action: #selector(setAutoHide(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = secs
            item.state = secs == autoHideSeconds ? .on : .off
            sub.addItem(item)
        }
        auto.submenu = sub
        menu.addItem(auto)

        if useNative {
            let reveal = NSMenuItem(title: "Show when hidden app updates", action: nil, keyEquivalent: "")
            let rsub = NSMenu()
            for (title, secs) in [("Off", 0.0), ("3 seconds", 3), ("5 seconds", 5), ("10 seconds", 10), ("30 seconds", 30)] {
                let item = NSMenuItem(title: title, action: #selector(setReveal(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = secs
                item.state = secs == revealSeconds ? .on : .off
                rsub.addItem(item)
            }
            reveal.submenu = rsub
            menu.addItem(reveal)
        }

        let iconMenuItem = NSMenuItem(title: "Icon", action: nil, keyEquivalent: "")
        let iconMenu = NSMenu()
        for (i, style) in Self.iconStyles.enumerated() {
            let item = NSMenuItem(title: style.name, action: #selector(setIcon(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            item.state = i == iconStyle ? .on : .off
            item.image = NSImage(systemSymbolName: style.collapsed, accessibilityDescription: nil)
            iconMenu.addItem(item)
        }
        iconMenuItem.submenu = iconMenu
        menu.addItem(iconMenuItem)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit HideMenu", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    @objc private func checkAccessibility() {
        if AXIsProcessTrusted() {
            let alert = NSAlert()
            alert.messageText = "Accessibility is on"
            alert.informativeText = "HideMenu can see your menu bar icons."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        } else {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            openAccessibility()
        }
    }

    @objc private func openAccessibility() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func appsMenuItem(title: String, apps: [(String, String, NSImage?)], action: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (name, id, icon) in apps {
            let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            if let small = icon?.copy() as? NSImage {
                small.size = NSSize(width: 16, height: 16)
                item.image = small
            }
            sub.addItem(item)
        }
        if apps.isEmpty { sub.addItem(withTitle: "None", action: nil, keyEquivalent: "") }
        parent.submenu = sub
        return parent
    }

    @objc private func hideApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        hiddenBundles.insert(id)
        shownBundles.remove(id)
        if isCollapsed { applyNativeHold() }
    }

    @objc private func showApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        shownBundles.insert(id)
        hiddenBundles.remove(id)
        if isCollapsed { applyNativeHold() }
    }

    @objc private func setAutoHide(_ sender: NSMenuItem) {
        autoHideSeconds = sender.representedObject as? Double ?? 0
        setCollapsed(isCollapsed)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("Login item error: \(error)")
        }
    }

    // Hidden Bar measured that macOS only honours the allow-list for apps in an Applications
    // folder; elsewhere it hides them anyway, including this toggle.
    private static var isInApplicationsFolder: Bool {
        Bundle.main.bundleURL.resolvingSymlinksInPath().path.contains("/Applications/")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
