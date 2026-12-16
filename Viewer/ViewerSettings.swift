// Réglages du Viewer (côté iMac) et leur fenêtre (⌘, ou ⌃⌥⌘, sur l'iMac).
// Modifiables aussi depuis le Mac (panneau iMacLink › iMac), ou en SSH, par exemple :
//   defaults write com.lucasaymard.imaclink.viewer keepAwake -int 2

import AppKit

enum KeepAwake: Int {
    case never = 0, whileConnected = 1, always = 2
}

final class ViewerSettings {
    static let shared = ViewerSettings()
    var onChange: ((String) -> Void)?       // nom du réglage modifié

    private let d = UserDefaults.standard

    private func int(_ key: String, _ def: Int) -> Int { d.object(forKey: key) as? Int ?? def }
    private func bool(_ key: String, _ def: Bool) -> Bool { d.object(forKey: key) as? Bool ?? def }
    private func store(_ value: Any, _ key: String) { d.set(value, forKey: key); onChange?(key) }

    /// Garder l'iMac éveillé (caffeinate -i) : toujours par défaut, pour qu'il reste joignable.
    var keepAwake: KeepAwake {
        get { KeepAwake(rawValue: int("keepAwake", 2)) ?? .always }
        set { store(newValue.rawValue, "keepAwake") }
    }
    /// Éteindre l'écran de l'iMac quand celui du Mac s'éteint.
    var sleepDisplayWithHost: Bool {
        get { bool("sleepDisplayWithHost", true) }
        set { store(newValue, "sleepDisplayWithHost") }
    }
    /// Sans connexion, éteindre l'écran après N minutes (0 = jamais).
    var blankAfterMinutes: Int {
        get { int("blankAfterMinutes", 5) }
        set { store(newValue, "blankAfterMinutes") }
    }
    var audioEnabled: Bool {
        get { bool("audioEnabled", true) }
        set { store(newValue, "audioEnabled") }
    }
    var audioBufferMs: Int {
        get { int("audioBufferMs", 60) }
        set { store(newValue, "audioBufferMs") }
    }
    /// Refuser le Wi-Fi : le Mac ne peut se connecter que par câble.
    var wiredOnly: Bool {
        get { bool("wiredOnly", true) }
        set { store(newValue, "wiredOnly") }
    }
    /// Délai sans nouvelles du Mac avant de considérer la connexion comme perdue.
    var timeoutSeconds: Int {
        get { int("timeoutSeconds", 4) }
        set { store(newValue, "timeoutSeconds") }
    }
    var showStats: Bool {
        get { bool("showStats", false) }
        set { store(newValue, "showStats") }
    }
    /// Langue de l'iMac : "auto" (par défaut) = celle du Mac connecté, sinon un code de L10n.languages.
    var language: String {
        get { d.string(forKey: "language") ?? "auto" }
        set { store(newValue, "language") }
    }
    /// Dernière langue envoyée par le Mac (utilisée en mode "auto", même hors connexion).
    var hostLanguage: String {
        get { d.string(forKey: "hostLanguage") ?? L10n.defaultCode }
        set { d.set(newValue, forKey: "hostLanguage"); onChange?("hostLanguage") }
    }
    /// La langue à afficher maintenant.
    var effectiveLanguage: String { language == "auto" ? hostLanguage : language }
}

/// Fenêtre de réglages, construite en AppKit (compatible macOS 10.15+).
final class SettingsWindowController: NSObject {
    private var window: NSWindow?
    private let settings = ViewerSettings.shared
    private let energyLabel = NSTextField(wrappingLabelWithString: "")
    private var loginBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let languageCodes = ["auto"] + L10n.languages.map { $0.code }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        // Reconstruite à chaque ouverture : les réglages (et la langue) ont pu changer depuis le Mac.
        window?.close()
        build()
        refreshEnergy()
        loginBox.state = ViewerPower.launchAtLogin ? .on : .off
        NSCursor.unhide()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 760),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("iMacLink Viewer Settings")
        w.level = .floating          // au-dessus de l'image plein écran
        w.isReleasedWhenClosed = false

        // --- Veille et réveil
        let keep = popup([L("Always (recommended)"), L("Only while the Mac is connected"), L("Never")],
                         selected: [2, 1, 0].firstIndex(of: settings.keepAwake.rawValue) ?? 0,
                         action: #selector(keepAwakeChanged(_:)))
        let sleepWithHost = checkbox(L("Turn the iMac's display off when the Mac's turns off"),
                                     settings.sleepDisplayWithHost, #selector(sleepWithHostChanged(_:)))
        let lockHint = note(L("On the iMac, turn off “Require password after screen saver begins or display is turned off” (System Preferences › Security & Privacy › General): otherwise the iMac's lock screen hides the Mac's picture after waking."))
        let blankValues = [1, 5, 15, 0]
        let blank = popup([L("%@ min", "1"), L("%@ min", "5"), L("%@ min", "15"), L("Never")],
                          selected: blankValues.firstIndex(of: settings.blankAfterMinutes) ?? 1,
                          action: #selector(blankChanged(_:)))
        energyLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        energyLabel.textColor = .secondaryLabelColor
        let applyEnergy = NSButton(title: L("Apply recommended energy settings…"), target: self,
                                   action: #selector(applyEnergy))

        // --- Connexion
        let wired = checkbox(L("Wired only (refuse Wi-Fi connections)"), settings.wiredOnly, #selector(wiredChanged(_:)))
        let timeoutValues = [2, 4, 8]
        let timeout = popup([L("%@ s", "2"), L("%@ s", "4"), L("%@ s", "8")],
                            selected: timeoutValues.firstIndex(of: settings.timeoutSeconds) ?? 1,
                            action: #selector(timeoutChanged(_:)))
        loginBox = NSButton(checkboxWithTitle: L("Open at login and relaunch after a crash"), target: self,
                            action: #selector(loginChanged(_:)))
        let autoLoginHint = note(L("For the iMac to start again without you after a power cut, also turn on automatic login: System Preferences › Users & Groups › Login Options (not possible with FileVault on)."))

        // --- Son et affichage
        let audio = checkbox(L("Play the Mac's sound"), settings.audioEnabled, #selector(audioChanged(_:)))
        let bufferValues = [40, 60, 100, 150]
        let buffer = popup([L("%@ ms", "40"), L("%@ ms", "60"), L("%@ ms", "100"), L("%@ ms", "150")],
                           selected: bufferValues.firstIndex(of: settings.audioBufferMs) ?? 1,
                           action: #selector(bufferChanged(_:)))
        let stats = checkbox(L("On-screen statistics (i key)"), settings.showStats, #selector(statsChanged(_:)))

        // --- Langue
        let language = popup(["🌐  " + L("Same as the Mac")] + L10n.languages.map { $0.menuTitle },
                             selected: languageCodes.firstIndex(of: settings.language) ?? 0,
                             action: #selector(languageChanged(_:)))

        let logs = NSButton(title: L("Open logs"), target: self, action: #selector(openLogs))
        let remote = note(L("All these settings can also be changed from the Mac: iMacLink panel › iMac. When the iMac's keyboard controls the Mac: ⌃⌥⌘, settings · ⌃⌥⌘I statistics · ⌃⌥⌘Q quit."))
        let tagline = NSTextField(labelWithAttributedString: TaglineStyle.attributed(size: NSFont.smallSystemFontSize, dark: false))
        tagline.maximumNumberOfLines = 0
        tagline.alignment = .left
        let about = NSButton(title: L("About…"), target: self, action: #selector(openAbout))
        let version = note(L("iMacLink Viewer %@ · %@ · ⌘Q to quit", Link.appVersion, machineModel()))

        let grid = NSGridView(views: [
            [header(L("Sleep and wake")), NSGridCell.emptyContentView],
            [label(L("Keep the iMac awake")), keep],
            [NSGridCell.emptyContentView, sleepWithHost],
            [NSGridCell.emptyContentView, lockHint],
            [label(L("No Mac: display off after")), blank],
            [NSGridCell.emptyContentView, energyLabel],
            [NSGridCell.emptyContentView, applyEnergy],
            [header(L("Connection")), NSGridCell.emptyContentView],
            [NSGridCell.emptyContentView, wired],
            [label(L("Connection lost after")), timeout],
            [NSGridCell.emptyContentView, loginBox],
            [NSGridCell.emptyContentView, autoLoginHint],
            [header(L("Sound and display")), NSGridCell.emptyContentView],
            [NSGridCell.emptyContentView, audio],
            [label(L("Audio buffer")), buffer],
            [NSGridCell.emptyContentView, stats],
            [label(L("Language")), language],
            [NSGridCell.emptyContentView, logs],
            [NSGridCell.emptyContentView, about],
            [NSGridCell.emptyContentView, remote],
            [NSGridCell.emptyContentView, tagline],
            [NSGridCell.emptyContentView, version],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        for field in [energyLabel, autoLoginHint, lockHint, remote, tagline] { field.preferredMaxLayoutWidth = 380 }

        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ])
        // Arabe : mise en page de droite à gauche.
        let direction: NSUserInterfaceLayoutDirection = L10n.shared.isRightToLeft ? .rightToLeft : .leftToRight
        content.userInterfaceLayoutDirection = direction
        grid.userInterfaceLayoutDirection = direction
        w.contentView = content
        window = w
    }

    // MARK: Fabrication des contrôles

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = L10n.shared.isRightToLeft ? .left : .right
        return l
    }
    private func header(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return l
    }
    private func note(_ s: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        l.textColor = .secondaryLabelColor
        return l
    }
    private func checkbox(_ title: String, _ on: Bool, _ action: Selector) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: self, action: action)
        b.state = on ? .on : .off
        return b
    }
    private func popup(_ items: [String], selected: Int, action: Selector) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: items)
        p.selectItem(at: selected)
        p.target = self
        p.action = action
        return p
    }

    private func refreshEnergy() {
        let st = ViewerPower.energyStatus()
        energyLabel.stringValue = st.text
        energyLabel.textColor = st.isRecommended ? .secondaryLabelColor : .systemOrange
    }

    // MARK: Actions

    @objc private func keepAwakeChanged(_ sender: NSPopUpButton) {
        settings.keepAwake = [KeepAwake.always, .whileConnected, .never][max(0, sender.indexOfSelectedItem)]
    }
    @objc private func sleepWithHostChanged(_ sender: NSButton) { settings.sleepDisplayWithHost = sender.state == .on }
    @objc private func blankChanged(_ sender: NSPopUpButton) {
        settings.blankAfterMinutes = [1, 5, 15, 0][max(0, sender.indexOfSelectedItem)]
    }
    @objc private func applyEnergy() {
        if let err = ViewerPower.applyRecommendedEnergy() {
            let a = NSAlert()
            a.messageText = L("Energy settings not applied")
            a.informativeText = err
            a.runModal()
        }
        refreshEnergy()
    }
    @objc private func wiredChanged(_ sender: NSButton) { settings.wiredOnly = sender.state == .on }
    @objc private func timeoutChanged(_ sender: NSPopUpButton) {
        settings.timeoutSeconds = [2, 4, 8][max(0, sender.indexOfSelectedItem)]
    }
    @objc private func loginChanged(_ sender: NSButton) {
        if let err = ViewerPower.setLaunchAtLogin(sender.state == .on) {
            let a = NSAlert()
            a.messageText = L("Launch at login")
            a.informativeText = err
            a.runModal()
        }
        sender.state = ViewerPower.launchAtLogin ? .on : .off
    }
    @objc private func audioChanged(_ sender: NSButton) { settings.audioEnabled = sender.state == .on }
    @objc private func bufferChanged(_ sender: NSPopUpButton) {
        settings.audioBufferMs = [40, 60, 100, 150][max(0, sender.indexOfSelectedItem)]
    }
    @objc private func statsChanged(_ sender: NSButton) { settings.showStats = sender.state == .on }
    @objc private func languageChanged(_ sender: NSPopUpButton) {
        let i = max(0, sender.indexOfSelectedItem)
        settings.language = i < languageCodes.count ? languageCodes[i] : "auto"
    }
    @objc private func openLogs() { NSWorkspace.shared.open(Log.directory) }
    @objc private func openAbout() { AboutPanel.show() }
}
