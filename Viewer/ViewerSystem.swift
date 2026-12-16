// Côté iMac : luminosité de l'écran, adresses MAC (réveil par le réseau), relance du Viewer,
// et l'écran d'attente affiché tant que le Mac n'envoie pas d'image.

import AppKit
import IOKit
import IOKit.graphics
import QuartzCore
import SystemConfiguration
import Darwin

// MARK: - Luminosité de l'écran intégré

enum Brightness {
    private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (UInt32, Float) -> Int32

    // DisplayServices (privé) : la méthode de Réglages Système, fiable sur Intel comme sur Apple Silicon.
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: GetFn? = {
        guard let h = handle, let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetFn.self)
    }()
    private static let setFn: SetFn? = {
        guard let h = handle, let sym = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(sym, to: SetFn.self)
    }()

    /// 0…1, ou nil si l'écran ne se règle pas (écran externe, par exemple).
    static func get(_ display: CGDirectDisplayID) -> Double? {
        if let f = getFn {
            var v: Float = 0
            if f(display, &v) == 0 { return Double(v) }
        }
        var result: Double?
        _ = forEachDisplayService { service in
            var v: Float = 0
            if IODisplayGetFloatParameter(service, 0, "brightness" as CFString, &v) == kIOReturnSuccess {
                result = Double(v)
                return true
            }
            return false
        }
        return result
    }

    @discardableResult
    static func set(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        let v = Float(min(max(value, 0), 1))
        if let f = setFn, f(display, v) == 0 { return true }
        return forEachDisplayService { service in
            IODisplaySetFloatParameter(service, 0, "brightness" as CFString, v) == kIOReturnSuccess
        }
    }

    /// Ancienne méthode IOKit (Mac Intel) si DisplayServices n'est pas là.
    private static func forEachDisplayService(_ body: (io_service_t) -> Bool) -> Bool {
        var iterator: io_iterator_t = 0
        // 0 = port IOKit par défaut (kIOMainPortDefault n'existe qu'à partir de macOS 12).
        guard IOServiceGetMatchingServices(0, IOServiceMatching("IODisplayConnect"), &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            let done = body(service)
            IOObjectRelease(service)
            if done { return true }
            service = IOIteratorNext(iterator)
        }
        return false
    }
}

// MARK: - Réseau et système

enum ViewerSystem {
    /// Adresses MAC des ports Ethernet de l'iMac (pas le Wi-Fi, le Bluetooth ni le Thunderbolt Bridge).
    static func wiredMACAddresses() -> [String] {
        let out = ViewerPower.run("/usr/sbin/networksetup", ["-listallhardwareports"]).1
        var macs: [String] = []
        var port = ""
        for raw in out.split(separator: "\n") {
            let line = String(raw)
            if line.hasPrefix("Hardware Port:") {
                port = line
            } else if line.hasPrefix("Ethernet Address:") {
                let skip = ["Wi-Fi", "AirPort", "Bluetooth", "Thunderbolt", "Bridge"].contains { port.contains($0) }
                let mac = line.replacingOccurrences(of: "Ethernet Address:", with: "")
                    .trimmingCharacters(in: .whitespaces).lowercased()
                if !skip, mac.count == 17, mac != "00:00:00:00:00:00", mac != "n/a", !macs.contains(mac) {
                    macs.append(mac)
                }
            }
        }
        return macs
    }

    /// Nom de l'iMac (Réglages › Partage), sans la résolution DNS lente de Host.current().
    static let computerName: String = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "iMac"

    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// Relance le Viewer : par launchd s'il tourne en agent (relance automatique), sinon par `open`.
    static func relaunch() {
        let uid = getuid()
        let loaded = ViewerPower.run("/bin/launchctl", ["print", "gui/\(uid)/\(ViewerPower.agentLabel)"]).0 == 0
        if ViewerPower.launchAtLogin && loaded {
            log("relance demandée par le Mac (launchd)")
            exit(3) // KeepAlive { SuccessfulExit = false } : launchd relance l'app
        }
        log("relance demandée par le Mac (open)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1.5; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

// MARK: - Écran d'attente

/// Vue dont le calque est un dégradé (même principe que MetalView : calque fourni par la vue).
final class GradientView: NSView {
    let gradient = CAGradientLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }
    override func makeBackingLayer() -> CALayer { gradient }
}

final class WaitingView: NSView {
    private let background = GradientView(frame: .zero)
    private let glow = GradientView(frame: .zero)
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "iMacLink")
    private let tagline = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let hint = NSTextField(labelWithString: "")
    private let footer = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        let gradient = background.gradient
        gradient.colors = [
            NSColor(srgbRed: 0.16, green: 0.10, blue: 0.36, alpha: 1).cgColor,
            NSColor(srgbRed: 0.08, green: 0.07, blue: 0.22, alpha: 1).cgColor,
            NSColor(srgbRed: 0.03, green: 0.06, blue: 0.17, alpha: 1).cgColor,
        ]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        background.frame = bounds
        background.autoresizingMask = [.width, .height]
        addSubview(background)

        // Halo violet derrière le logo.
        let halo = glow.gradient
        halo.type = .radial
        halo.colors = [NSColor(srgbRed: 0.50, green: 0.38, blue: 1.0, alpha: 0.35).cgColor,
                       NSColor(srgbRed: 0.50, green: 0.38, blue: 1.0, alpha: 0).cgColor]
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        addSubview(glow)

        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false

        title.font = .systemFont(ofSize: 46, weight: .bold)
        title.textColor = .white

        // Le slogan, discret sous le titre.
        let italic = NSFontManager.shared.convert(.systemFont(ofSize: 17, weight: .regular), toHaveTrait: .italicFontMask)
        tagline.font = italic
        tagline.textColor = NSColor.white.withAlphaComponent(0.5)
        tagline.alignment = .center
        tagline.attributedStringValue = TaglineStyle.attributed(size: 17, dark: true)

        message.font = .systemFont(ofSize: 22, weight: .regular)
        message.textColor = NSColor.white.withAlphaComponent(0.85)
        message.alignment = .center
        message.maximumNumberOfLines = 0
        message.preferredMaxLayoutWidth = 900

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.isDisplayedWhenStopped = false

        hint.font = .systemFont(ofSize: 15, weight: .medium)
        hint.textColor = NSColor.white.withAlphaComponent(0.45)
        hint.alignment = .center

        footer.font = .systemFont(ofSize: 13)
        footer.textColor = NSColor.white.withAlphaComponent(0.35)
        footer.alignment = .center

        let stack = NSStackView(views: [icon, title, tagline, message, spinner, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 22
        stack.setCustomSpacing(8, after: title)
        stack.setCustomSpacing(34, after: tagline)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        footer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footer)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 168),
            icon.heightAnchor.constraint(equalToConstant: 168),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -30),
            message.widthAnchor.constraint(lessThanOrEqualToConstant: 900),
            footer.centerXAnchor.constraint(equalTo: centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -28),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height) * 0.9
        glow.frame = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2 + 120, width: side, height: side)
    }

    func show(_ text: String, busy: Bool, hint hintText: String) {
        message.stringValue = text
        hint.stringValue = hintText
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        if isHidden || alphaValue < 1 {
            layer?.removeAllAnimations()
            isHidden = false
            alphaValue = 1
        }
    }

    func setFooter(_ text: String) { footer.stringValue = text }
    /// Retraduit le slogan (changement de langue).
    func refreshTagline() { tagline.attributedStringValue = TaglineStyle.attributed(size: 17, dark: true) }


    func fadeOut() {
        guard !isHidden else { return }
        spinner.stopAnimation(nil)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            self.animator().alphaValue = 0
        }, completionHandler: {
            if self.alphaValue == 0 { self.isHidden = true }
        })
    }
}

// MARK: - À propos (panneau standard de macOS, avec l'auteur et l'historique)

enum AboutPanel {
    static func show() {
        let credits = NSMutableAttributedString()
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let bold = NSFont.boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        credits.append(TaglineStyle.attributed(size: NSFont.smallSystemFontSize, dark: false))
        credits.append(NSAttributedString(string: "\n\n" + L("Created by %@", Changelog.author) + "\n\n",
                                          attributes: [.font: bold, .foregroundColor: NSColor.labelColor, .paragraphStyle: center]))
        credits.append(NSAttributedString(string: L("What's new") + "\n", attributes: [.font: bold, .foregroundColor: NSColor.labelColor]))
        for entry in Changelog.entries {
            credits.append(NSAttributedString(string: "\n\(entry.version)  ·  \(entry.date)\n",
                                              attributes: [.font: bold, .foregroundColor: NSColor.labelColor]))
            for item in Changelog.items(entry) {
                credits.append(NSAttributedString(string: "•  \(item)\n",
                                                  attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]))
            }
        }
        credits.append(NSAttributedString(string: "\n" + L("Open-source prototype, no warranty."),
                                          attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]))
        NSCursor.unhide()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "iMacLink Viewer",
            .applicationVersion: Link.appVersion,
            .version: L("Protocol") + " \(Link.protocolVersion)",
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© \(Changelog.year) \(Changelog.author)",
        ])
    }
}

// MARK: - Slogan mis en forme (côté iMac : la moitié « corps » en valeur)

enum TaglineStyle {
    /// Le slogan avec la moitié « corps » (le côté iMac) mise en valeur.
    static func attributed(size: CGFloat, dark: Bool) -> NSAttributedString {
        let regular = NSFontManager.shared.convert(.systemFont(ofSize: size, weight: .regular), toHaveTrait: .italicFontMask)
        let strong = NSFontManager.shared.convert(.systemFont(ofSize: size, weight: .semibold), toHaveTrait: .italicFontMask)
        let violet = NSColor(srgbRed: dark ? 0.72 : 0.47, green: dark ? 0.62 : 0.37, blue: dark ? 1.0 : 0.98, alpha: 1)
        let dim = dark ? NSColor.white.withAlphaComponent(0.5) : NSColor.secondaryLabelColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let out = NSMutableAttributedString()
        for part in Tagline.parts(.body) {
            out.append(NSAttributedString(string: part.text, attributes: [
                .font: part.highlighted ? strong : regular,
                .foregroundColor: part.highlighted ? violet : dim,
                .paragraphStyle: paragraph,
            ]))
        }
        return out
    }
}
