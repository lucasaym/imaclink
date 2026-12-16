// Panneau de la barre de menus (SwiftUI dans un NSPopover), à la place de l'ancien menu.
//
// Compilable avec les seuls Command Line Tools : pas de @State ni de macros, uniquement
// ObservableObject + Binding(get:set:). Tout l'état vit dans HostSession et PowerManager ;
// HostModel ne fait que le présenter et prévenir SwiftUI quand il change.

import AppKit
import SwiftUI

let brandViolet = Color(red: 0.47, green: 0.37, blue: 0.98)
let brandBlue = Color(red: 0.25, green: 0.42, blue: 0.95)

// MARK: - Modèle

final class HostModel: ObservableObject {
    let session: HostSession
    let power = PowerManager.shared
    var visible = false
    var onQuit: (() -> Void)?
    /// false pendant les captures d'écran (--snapshots) : rien n'est enregistré dans les réglages.
    var persist = true

    @Published var openSection: String = UserDefaults.standard.string(forKey: "ui.openSection") ?? "display" {
        didSet { if persist { UserDefaults.standard.set(openSection, forKey: "ui.openSection") } }
    }
    @Published var showAbout = false
    @Published var renameDraft = ""
    @Published var notice: String?
    @Published private(set) var clamshellAuthorized = false

    private var brightnessSentAt: CFAbsoluteTime = 0
    private var noticeWork: DispatchWorkItem?

    init(session: HostSession) {
        self.session = session
        renameDraft = session.options.displayName
    }

    /// Prévient SwiftUI (seulement panneau ouvert : inutile de redessiner un panneau caché).
    func changed() {
        if visible { objectWillChange.send() }
    }

    func willOpen() {
        // `sudo -l` coûte quelques millisecondes : vérifié à l'ouverture seulement.
        clamshellAuthorized = PowerManager.hasBattery && power.clamshellAuthorized
        renameDraft = session.options.displayName
        showAbout = false
        visible = true
        objectWillChange.send()
    }

    func didClose() {
        visible = false
        notice = nil
    }

    func toggleSection(_ id: String) {
        openSection = openSection == id ? "" : id
    }

    func toggleAbout() {
        showAbout.toggle()
    }

    func flash(_ text: String) {
        notice = text
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    // MARK: Raccourcis de lecture

    var o: HostOptions { session.options }
    var connected: Bool { session.connected }
    var viewer: ViewerState? { connected ? session.viewerState : nil }
    var isLaptop: Bool { PowerManager.hasBattery }

    // MARK: Actions — diffusion et affichage

    func toggleRun() {
        if session.running { session.stop() } else { session.start() }
        changed()
    }

    private func apply(restart: Bool, _ change: (inout HostOptions) -> Void) {
        change(&session.options)
        session.options.save()
        if restart && session.running { session.restart() }
        changed()
    }

    func setMirror(_ on: Bool) {
        guard on != o.mirror else { return }
        apply(restart: true) { $0.mirror = on }
    }
    func setPosition(_ p: ViewerPosition) {
        apply(restart: false) { $0.position = p }
        session.arrangeVirtualDisplay()
    }
    func commitRename() {
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != o.displayName else { renameDraft = o.displayName; return }
        apply(restart: true) { $0.displayName = name }
        flash(L("Display renamed “%@”", name))
    }
    func setQuality(_ key: String) {
        session.setQuality(key)
        changed()
    }
    func setLocalCursor(_ on: Bool) { apply(restart: true) { $0.localCursor = on } }
    func setLZ4(_ on: Bool) { apply(restart: true) { $0.lz4 = on } }
    func setWiFi(_ on: Bool) { apply(restart: true) { $0.allowWiFi = on } }
    func setWakeIMac(_ on: Bool) { apply(restart: false) { $0.wakeIMac = on } }

    // MARK: Son

    func setAudio(_ on: Bool) {
        apply(restart: false) { $0.audio = on }
        session.audioSettingsChanged()
    }
    func setMuteMac(_ on: Bool) {
        apply(restart: false) { $0.muteMacSpeakers = on }
        session.audioSettingsChanged()
    }

    // MARK: Clavier et souris de l'iMac

    func setForwardInput(_ on: Bool) {
        if on && !Permissions.accessibility { Permissions.requestAccessibility() }
        session.setForwardInput(on)
        changed()
    }

    // MARK: Énergie du Mac

    func setSleepMode(_ m: SleepMode) { power.sleepMode = m; changed() }
    func setKeepDisplay(_ on: Bool) { power.keepDisplayOn = on; changed() }
    func setLaunchAtLogin(_ on: Bool) { power.launchAtLogin = on; changed() }

    func setClosedLid(_ on: Bool) {
        if on {
            let alert = NSAlert()
            alert.messageText = L("Turn on closed-lid mode?")
            alert.informativeText = L("While an iMac is connected, the Mac no longer sleeps, even with the lid closed. It turns this off by itself 2 minutes after the iMac disconnects, below %@ battery, when overheating, and when you quit iMacLink. Don't put the Mac in a bag while streaming.", "\(PowerManager.batteryFloor) %")
            alert.addButton(withTitle: L("Turn On"))
            alert.addButton(withTitle: L("Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { changed(); return }
        }
        power.closedLid = on
        changed()
    }

    func toggleAuthorization() {
        let error = clamshellAuthorized ? power.removeAuthorization() : power.installAuthorization()
        if let e = error { Diagnostics.alert(L("Authorization"), e) }
        clamshellAuthorized = power.clamshellAuthorized
        if !clamshellAuthorized && power.closedLid { power.closedLid = false }
        changed()
    }

    var clamshellNote: String {
        if !clamshellAuthorized { return L("Needs a one-time administrator authorization.") }
        if power.clamshellOn { return L("Active: the Mac stays awake with the lid closed.") }
        if let p = power.lastClamshellProblem { return L(p) }
        return power.closedLid ? L("Turns on as soon as an iMac is connected.")
            : L("Turned off below %@ battery and when overheating.", "\(PowerManager.batteryFloor) %")
    }

    // MARK: iMac (réglages du Viewer à distance)

    func setViewer<T>(_ path: WritableKeyPath<ViewerState, T>, _ value: T, _ cmd: ViewerCommand) {
        session.setViewerSetting(cmd) { $0[keyPath: path] = value }
        changed()
    }

    /// Curseur de luminosité : au plus 20 envois par seconde, plus la valeur finale.
    func setBrightness(_ v: Double, final: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        let send = final || now - brightnessSentAt > 0.05
        if send { brightnessSentAt = now }
        session.setViewerSetting(send ? ViewerCommand("brightness", double: v) : nil) { $0.brightness = v }
        changed()
    }

    func applyViewerEnergy() {
        session.sendViewerCommand(ViewerCommand("applyEnergy"))
        flash(L("Enter the iMac's administrator password on its screen."))
    }
    func sleepIMacDisplay() { session.sendViewerCommand(ViewerCommand("sleepDisplay")) }
    func relaunchViewer() {
        session.sendViewerCommand(ViewerCommand("relaunch"))
        flash(L("The Viewer is restarting, reconnecting in a few seconds…"))
    }
    func wakeIMac() {
        if session.wakeIMac() {
            flash(L("Wake-up packet sent to the iMac."))
        } else {
            flash(L("iMac address unknown: connect it once so the Mac learns it."))
        }
        changed()
    }

    // MARK: Divers

    func exportDiagnostics() {
        flash(L("Exporting diagnostics…"))
        let summary = session.diagnosticsSummary()
        session.requestViewerLog { viewerLog in
            Diagnostics.export(summary: summary, viewerLog: viewerLog)
            self.notice = nil
        }
    }
    func openLogs() { NSWorkspace.shared.open(Log.directory) }
    func quit() { onQuit?() }

    // MARK: Textes de l'en-tête

    var statusColor: Color {
        if connected { return .green }
        return session.running ? .orange : Color.secondary
    }
    var statusTitle: String {
        if connected {
            return o.mirror ? L("Mirroring to %@", session.viewer.name) : L("Extended display on %@", session.viewer.name)
        }
        return session.running ? session.lastStatus : L("Stopped")
    }

    // MARK: Langue

    /// Réglage enregistré : "en" par défaut, "system" ou un code de L10n.languages.
    var languageSetting: String { UserDefaults.standard.string(forKey: "language") ?? L10n.defaultCode }

    func setLanguage(_ setting: String) {
        UserDefaults.standard.set(setting, forKey: "language")
        L10n.shared.use(setting)
        log("langue : \(setting) → \(L10n.shared.code)")
        // L'iMac suit la langue du Mac (sauf s'il a sa propre langue dans ses réglages).
        session.sendViewerCommand(ViewerCommand("language", string: L10n.shared.code))
        onLanguageChange?()
        objectWillChange.send()
    }
    var onLanguageChange: (() -> Void)?
}

// MARK: - Briques d'interface
//
// Règles de mise en page, pour que rien ne déborde quelle que soit la langue :
// - le panneau a une taille fixe (PanelView.size) : il ne se redimensionne jamais, donc ne tressaute pas ;
// - les textes passent à la ligne, les menus déroulants ont une largeur fixe ;
// - les rangées de boutons passent en colonne si elles ne tiennent pas (ViewThatFits) ;
// - les chiffres qui changent toutes les secondes sont à chasse fixe.

struct Card<Content: View>: View {
    var minHeight: CGFloat? = nil
    let content: Content
    init(minHeight: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.minHeight = minHeight
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) { content }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.055)))
    }
}

struct SectionCard<Content: View>: View {
    @ObservedObject var model: HostModel
    let id: String
    let icon: String
    let title: String
    let summary: String
    let shortSummary: String
    let content: Content

    /// `shortSummary` : version courte affichée si `summary` ne tient pas à côté du titre.
    init(model: HostModel, id: String, icon: String, title: String, summary: String, shortSummary: String = "",
         @ViewBuilder content: () -> Content) {
        self.model = model; self.id = id; self.icon = icon; self.title = title; self.summary = summary
        self.shortSummary = shortSummary
        self.content = content()
    }

    var isOpen: Bool { model.openSection == id }

    private func summaryText(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1).truncationMode(.tail)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: { withAnimation(.easeInOut(duration: 0.15)) { model.toggleSection(id) } }) {
                HStack(spacing: 10) {
                    IconBadge(symbol: icon)
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 6)
                    if !isOpen {
                        ViewThatFits(in: .horizontal) {
                            summaryText(summary).fixedSize()
                            if !shortSummary.isEmpty { summaryText(shortSummary).fixedSize() }
                            summaryText(summary)
                        }
                    }
                    Image(systemName: isOpen ? "chevron.down"
                                          : (L10n.shared.isRightToLeft ? "chevron.left" : "chevron.right"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 12)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 11) { content }
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.055)))
        .id(id)   // repère pour faire défiler jusqu'à la section ouverte
    }
}

struct IconBadge: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [brandViolet, brandBlue], startPoint: .topLeading, endPoint: .bottomTrailing)))
    }
}

struct ValueRow: View {
    let label: String
    let value: String
    var detail: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundColor(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(width: 96, alignment: .leading)
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit()
                .lineLimit(1).truncationMode(.middle)
            if !detail.isEmpty {
                Text(detail).font(.system(size: 11)).foregroundColor(.secondary).monospacedDigit()
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
    }
}

struct ToggleRow: View {
    let title: String
    var detail: String = ""
    let isOn: Binding<Bool>
    var enabled = true
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// Un choix : menu déroulant de largeur fixe à droite du titre, ou boutons segmentés sous le titre.
struct PickerRow<Value: Hashable>: View {
    let title: String
    let selection: Binding<Value>
    let options: [(Value, String)]
    var segmented = false
    var enabled = true

    var body: some View {
        Group {
            if segmented {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    picker.pickerStyle(.segmented)
                }
            } else {
                HStack(spacing: 10) {
                    Text(title).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    picker.pickerStyle(.menu).frame(width: 140, alignment: .trailing)
                }
            }
        }
        .controlSize(.small)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private var picker: some View {
        Picker("", selection: selection) {
            ForEach(options.indices, id: \.self) { i in
                Text(options[i].1).tag(options[i].0)
            }
        }
        .labelsHidden()
    }
}

struct Note: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Banner: View {
    let symbol: String
    let text: String
    let button: String
    let action: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundColor(.orange).font(.system(size: 14, weight: .semibold))
            Text(text).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action).controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.14)))
    }
}

struct SmallButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12)).lineLimit(1)
            }
        }
        .controlSize(.small)
    }
}

/// Deux boutons côte à côte, ou l'un sous l'autre s'ils ne tiennent pas sur la largeur.
struct ButtonPair: View {
    let first: SmallButton
    let second: SmallButton
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { first; second; Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 6) { first; second }
        }
    }
}

/// Le slogan, avec la moitié de ce côté (cerveau pour le Mac) mise en valeur.
struct TaglineText: View {
    var size: CGFloat = 11
    /// Langue au moment où la vue est créée : sans ce champ, SwiftUI croit la vue inchangée
    /// (même taille) et garde le slogan dans l'ancienne langue.
    var lang = L10n.shared.code
    var body: some View {
        Tagline.parts(.brain).reduce(Text(verbatim: "")) { acc, part in
            acc + Text(part.text)
                .font(.system(size: size, weight: part.highlighted ? .semibold : .regular).italic())
                .foregroundColor(part.highlighted ? brandViolet : .secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Panneau

struct PanelView: View {
    @ObservedObject var model: HostModel

    /// Taille fixe : le panneau ne change jamais de taille, il défile à l'intérieur.
    static let size = CGSize(width: 380, height: 640)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            permissionBanners
            if model.showAbout {
                AboutView(model: model)
            } else {
                statusCard
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 8) {
                            displaySection
                            soundSection
                            inputSection
                            energySection
                            iMacSection
                            advancedSection
                        }
                        .padding(.bottom, 6)
                    }
                    // Une section ouverte en bas de liste remonte d'elle-même : son contenu
                    // n'est plus caché sous le pied du panneau (qui, lui, ne bouge pas).
                    .onChange(of: model.openSection) { id in
                        guard !id.isEmpty else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
                        }
                    }
                }
            }
            footer
        }
        .padding(14)
        .frame(width: PanelView.size.width, height: PanelView.size.height, alignment: .top)
        .overlay(alignment: .bottom) { noticeToast }
        .tint(brandViolet)
        .environment(\.layoutDirection, L10n.shared.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 11) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "iMacLink").font(.system(size: 16, weight: .bold))
                HStack(spacing: 6) {
                    Circle().fill(model.statusColor).frame(width: 7, height: 7)
                    Text(model.statusTitle).font(.system(size: 11.5)).foregroundColor(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: model.toggleRun) {
                Image(systemName: "power")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(model.session.running
                        ? AnyShapeStyle(LinearGradient(colors: [brandViolet, brandBlue], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Color.gray.opacity(0.55))))
            }
            .buttonStyle(.plain)
            .help(model.session.running ? L("Stop streaming") : L("Start streaming"))
        }
    }

    @ViewBuilder private var permissionBanners: some View {
        if !Permissions.screenRecording {
            Banner(symbol: "exclamationmark.triangle.fill",
                   text: L("Allow “iMacLink Host” in Screen Recording, then relaunch the app."),
                   button: L("Settings…")) { Permissions.openSettings("Privacy_ScreenCapture") }
        }
        if model.o.forwardInput && !Permissions.accessibility {
            Banner(symbol: "keyboard",
                   text: L("The iMac's keyboard and mouse need the Accessibility permission."),
                   button: L("Settings…")) { Permissions.openSettings("Privacy_Accessibility") }
        }
    }

    /// Message temporaire posé par-dessus le bas du panneau : il ne pousse rien.
    @ViewBuilder private var noticeToast: some View {
        if let n = model.notice {
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundColor(brandViolet)
                Text(n).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(brandViolet.opacity(0.5), lineWidth: 1))
            .padding(.horizontal, 14)
            .padding(.bottom, 74)
        }
    }

    // MARK: État
    // Hauteur minimale commune à tous les états : elle ne bouge pas pendant la diffusion.
    // (Une hauteur maximale écrasait la 5e ligne, réduite automatiquement.)

    private var statusCard: some View {
        Card(minHeight: 128) {
            if model.connected {
                let s = model.session.stats
                ValueRow(label: L("Connection"), value: model.session.link.label)
                ValueRow(label: L("iMac"), value: model.session.viewer.name,
                         detail: "\(model.session.viewer.pxW)×\(model.session.viewer.pxH)")
                ValueRow(label: L("Picture"), value: model.session.rungLabel.isEmpty ? "—" : model.session.rungLabel,
                         detail: model.o.quality == "auto" ? L("automatic") : "")
                ValueRow(label: L("Latency"), value: L("%@ ms", String(format: "%.0f", s.latencyMs)),
                         detail: L("ping %@ ms", String(format: "%.1f", s.pingMs)))
                ValueRow(label: L("Throughput"), value: L("%@ Mbit/s", String(format: "%.0f", s.mbps)),
                         detail: L("%@ fps", String(format: "%.0f", s.fps)))
            } else if model.session.running {
                HStack(alignment: .top, spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.session.lastStatus).font(.system(size: 12)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                if !model.session.knownMACs.isEmpty {
                    SmallButton(title: L("Wake the iMac"), symbol: "sunrise", action: model.wakeIMac)
                }
            } else {
                Text(L("Stopped")).font(.system(size: 12)).foregroundColor(.secondary)
                Spacer(minLength: 0)
                SmallButton(title: L("Start streaming"), symbol: "play.fill", action: model.toggleRun)
            }
        }
    }

    // MARK: Affichage

    private var displaySummary: String {
        if model.o.mirror { return L("Mirroring") }
        switch model.o.position {
        case .manual: return L("Extended display")
        case .left: return L("Extended, left")
        case .right: return L("Extended, right")
        case .above: return L("Extended, above")
        case .below: return L("Extended, below")
        }
    }

    private var displaySection: some View {
        SectionCard(model: model, id: "display", icon: "display.2", title: L("Display"), summary: displaySummary) {
            PickerRow(title: L("Mode"),
                      selection: Binding(get: { model.o.mirror }, set: { model.setMirror($0) }),
                      options: [(false, L("Extended display")), (true, L("Mirroring"))], segmented: true)
            PickerRow(title: L("iMac position"),
                      selection: Binding(get: { model.o.position }, set: { model.setPosition($0) }),
                      options: [(ViewerPosition.manual, L("As in Displays settings")), (.left, L("Left of the Mac")),
                                (.right, L("Right of the Mac")), (.above, L("Above")), (.below, L("Below"))],
                      enabled: !model.o.mirror)
            HStack(spacing: 8) {
                Text(L("Display name")).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TextField("iMac 5K", text: $model.renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: model.renameDraft != model.o.displayName ? 104 : 140)
                    .onSubmit { model.commitRename() }
                if model.renameDraft != model.o.displayName {
                    Button(L("OK")) { model.commitRename() }.controlSize(.small).frame(width: 28)
                }
            }
            .disabled(model.o.mirror)
            .opacity(model.o.mirror ? 0.45 : 1)
            PickerRow(title: L("Quality"),
                      selection: Binding(get: { model.o.quality }, set: { model.setQuality($0) }),
                      options: [("auto", L("Automatic")), ("BC7-60", L("BC7 · 60 fps (sharpest)")), ("BC1-60", L("%@ · %@ fps", "BC1", "60")),
                                ("BC1-30", L("%@ · %@ fps", "BC1", "30")), ("HEVC-60", L("HEVC · 60 fps (Wi-Fi)"))])
            ToggleRow(title: L("Native iMac cursor"),
                      detail: L("Drawn by the iMac itself: zero latency."),
                      isOn: Binding(get: { model.o.localCursor }, set: { model.setLocalCursor($0) }))
        }
    }

    // MARK: Son

    private var soundSection: some View {
        SectionCard(model: model, id: "sound", icon: "speaker.wave.2.fill", title: L("Sound"),
                    summary: model.o.audio ? L("On the iMac") : L("On the Mac")) {
            ToggleRow(title: L("Mac sound on the iMac's speakers"),
                      detail: L("macOS 14.2 or later. “System audio recording” permission on first use."),
                      isOn: Binding(get: { model.o.audio }, set: { model.setAudio($0) }))
            ToggleRow(title: L("Mute the Mac's speakers meanwhile"),
                      isOn: Binding(get: { model.o.muteMacSpeakers }, set: { model.setMuteMac($0) }),
                      enabled: model.o.audio)
            Note(text: L("The volume follows the Mac's volume keys."))
        }
    }

    // MARK: Clavier et souris

    private var inputSection: some View {
        SectionCard(model: model, id: "input", icon: "keyboard.fill", title: L("iMac keyboard and mouse"),
                    summary: model.o.forwardInput ? L("Control the Mac") : L("Off"),
                    shortSummary: model.o.forwardInput ? L("On") : L("Off")) {
            ToggleRow(title: L("Control the Mac with the iMac's keyboard and mouse"),
                      detail: L("Perfect with the lid closed. On the iMac: ⌃⌥⌘Q quits the Viewer, ⌃⌥⌘, opens its settings."),
                      isOn: Binding(get: { model.o.forwardInput }, set: { model.setForwardInput($0) }))
            if model.o.forwardInput && !Permissions.accessibility {
                HStack(spacing: 8) {
                    Note(text: L("Accessibility permission missing: input is ignored."), color: .orange)
                    Button(L("Allow…")) { Permissions.requestAccessibility(); Permissions.openSettings("Privacy_Accessibility") }
                        .controlSize(.small)
                }
            }
            Note(text: L("⌘Tab, Spotlight and Mission Control stay on the iMac. A key press or a click wakes the Mac's display."))
        }
    }

    // MARK: Énergie du Mac

    private var energySummary: String {
        switch model.power.sleepMode {
        case .never: return L("Normal sleep")
        case .whileStreaming: return model.power.closedLid ? L("Awake, lid closed") : L("Awake while streaming")
        case .always: return L("Always awake")
        }
    }

    private var energySection: some View {
        SectionCard(model: model, id: "energy", icon: "bolt.fill", title: L("Mac energy"), summary: energySummary) {
            PickerRow(title: L("Prevent the Mac from sleeping"),
                      selection: Binding(get: { model.power.sleepMode }, set: { model.setSleepMode($0) }),
                      options: [(SleepMode.never, L("Never")), (.whileStreaming, L("While streaming")), (.always, L("Always"))],
                      segmented: true)
            ToggleRow(title: L("Keep the Mac's display on"),
                      detail: L("Otherwise, when the Mac's display sleeps, so does the iMac's."),
                      isOn: Binding(get: { model.power.keepDisplayOn }, set: { model.setKeepDisplay($0) }))
            if model.isLaptop {
                ToggleRow(title: L("Closed-lid mode"),
                          detail: model.clamshellNote,
                          isOn: Binding(get: { model.power.closedLid }, set: { model.setClosedLid($0) }),
                          enabled: model.clamshellAuthorized)
                SmallButton(title: model.clamshellAuthorized ? L("Remove authorization…") : L("Install authorization…"),
                            symbol: model.clamshellAuthorized ? "lock.open" : "lock.shield",
                            action: model.toggleAuthorization)
            }
            ToggleRow(title: L("Open iMacLink at login"),
                      isOn: Binding(get: { model.power.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        }
    }

    // MARK: iMac

    private var iMacSummary: String {
        guard let v = model.viewer else { return L("Not connected") }
        if v.brightness >= 0 { return L("Brightness %@", String(format: "%.0f %%", v.brightness * 100)) }
        return L("Connected")
    }

    private var iMacSection: some View {
        SectionCard(model: model, id: "imac", icon: "desktopcomputer", title: L("iMac"), summary: iMacSummary) {
            if let v = model.viewer {
                iMacControls(v)
            } else {
                Note(text: model.connected
                     ? L("The iMac's Viewer is too old to be set from here: redeploy it.")
                     : L("Connect the iMac to adjust its Viewer from this Mac."))
                if !model.session.knownMACs.isEmpty {
                    SmallButton(title: L("Wake the iMac"), symbol: "sunrise", action: model.wakeIMac)
                }
            }
        }
    }

    /// En trois groupes : sous macOS 13, un bloc SwiftUI accepte au plus 10 vues.
    @ViewBuilder private func iMacControls(_ v: ViewerState) -> some View {
        Group { iMacDisplayControls(v) }
        Group { iMacConnectionControls(v) }
        Group {
            ToggleRow(title: L("Open the Viewer at login"),
                      detail: L("And relaunch it if it crashes."),
                      isOn: Binding(get: { v.launchAtLogin },
                                    set: { model.setViewer(\.launchAtLogin, $0, ViewerCommand("launchAtLogin", bool: $0)) }))
            ToggleRow(title: L("Statistics on the iMac's screen"),
                      isOn: Binding(get: { v.showStats }, set: { model.setViewer(\.showStats, $0, ViewerCommand("showStats", bool: $0)) }))
            energyLine(v)
            ButtonPair(first: SmallButton(title: L("Turn display off"), symbol: "moon.fill", action: model.sleepIMacDisplay),
                       second: SmallButton(title: L("Relaunch Viewer"), symbol: "arrow.clockwise", action: model.relaunchViewer))
        }
    }

    @ViewBuilder private func iMacDisplayControls(_ v: ViewerState) -> some View {
        if v.brightness >= 0 {
            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundColor(.secondary)
                Slider(value: Binding(get: { model.viewer?.brightness ?? v.brightness },
                                      set: { model.setBrightness($0, final: false) }),
                       in: 0...1,
                       onEditingChanged: { editing in
                           if !editing { model.setBrightness(model.viewer?.brightness ?? v.brightness, final: true) }
                       })
                    .controlSize(.small)
                Image(systemName: "sun.max.fill").foregroundColor(.secondary)
            }
        }
        PickerRow(title: L("Keep the iMac awake"),
                  selection: Binding(get: { v.keepAwake }, set: { model.setViewer(\.keepAwake, $0, ViewerCommand("keepAwake", int: $0)) }),
                  options: [(2, L("Always")), (1, L("Mac connected")), (0, L("Never"))])
        ToggleRow(title: L("Turn its display off with the Mac's"),
                  isOn: Binding(get: { v.sleepDisplayWithHost },
                                set: { model.setViewer(\.sleepDisplayWithHost, $0, ViewerCommand("sleepDisplayWithHost", bool: $0)) }))
        PickerRow(title: L("No Mac: display off after"),
                  selection: Binding(get: { v.blankAfterMinutes },
                                     set: { model.setViewer(\.blankAfterMinutes, $0, ViewerCommand("blankAfterMinutes", int: $0)) }),
                  options: [(1, L("%@ min", "1")), (5, L("%@ min", "5")), (15, L("%@ min", "15")), (0, L("Never"))])
    }

    @ViewBuilder private func iMacConnectionControls(_ v: ViewerState) -> some View {
        ToggleRow(title: L("Sound on the iMac"),
                  isOn: Binding(get: { v.audioEnabled },
                                set: { model.setViewer(\.audioEnabled, $0, ViewerCommand("audioEnabled", bool: $0)) }))
        PickerRow(title: L("Audio buffer"),
                  selection: Binding(get: { v.audioBufferMs },
                                     set: { model.setViewer(\.audioBufferMs, $0, ViewerCommand("audioBufferMs", int: $0)) }),
                  options: [(40, L("%@ ms", "40")), (60, L("%@ ms", "60")), (100, L("%@ ms", "100")), (150, L("%@ ms", "150"))],
                  enabled: v.audioEnabled)
        ToggleRow(title: L("Wired only"),
                  detail: L("The iMac refuses Wi-Fi connections."),
                  isOn: Binding(get: { v.wiredOnly }, set: { model.setViewer(\.wiredOnly, $0, ViewerCommand("wiredOnly", bool: $0)) }))
        PickerRow(title: L("Connection lost after"),
                  selection: Binding(get: { v.timeoutSeconds },
                                     set: { model.setViewer(\.timeoutSeconds, $0, ViewerCommand("timeoutSeconds", int: $0)) }),
                  options: [(2, L("%@ s", "2")), (4, L("%@ s", "4")), (8, L("%@ s", "8"))])
    }

    @ViewBuilder private func energyLine(_ v: ViewerState) -> some View {
        let sleep = v.energySleepMinutes < 0 ? "?" : (v.energySleepMinutes == 0 ? L("never") : L("%@ min", String(v.energySleepMinutes)))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: v.energyRecommended ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(v.energyRecommended ? .green : .orange)
                Text(L("iMac energy")).font(.system(size: 12.5))
            }
            Note(text: L("System sleep: %@ · wake on network: %@ · restart after power loss: %@",
                         sleep, v.wakeOnNetwork ? L("yes") : L("no"), v.autoRestart ? L("yes") : L("no")))
            if !v.energyRecommended {
                SmallButton(title: L("Apply recommended energy settings…"), symbol: "wand.and.stars", action: model.applyViewerEnergy)
            }
        }
    }

    // MARK: Avancé

    private var advancedSection: some View {
        SectionCard(model: model, id: "advanced", icon: "slider.horizontal.3", title: L("Advanced"), summary: "") {
            ToggleRow(title: L("LZ4 compression (BC7/BC1)"),
                      detail: L("Less bandwidth, a bit more computing."),
                      isOn: Binding(get: { model.o.lz4 }, set: { model.setLZ4($0) }))
            ToggleRow(title: L("Allow Wi-Fi"),
                      detail: L("Slower: switches to HEVC."),
                      isOn: Binding(get: { model.o.allowWiFi }, set: { model.setWiFi($0) }))
            ToggleRow(title: L("Wake the iMac over the network"),
                      detail: L("When it hasn't answered for 5 s (Wake-on-LAN, Ethernet cable)."),
                      isOn: Binding(get: { model.o.wakeIMac }, set: { model.setWakeIMac($0) }))
            permissionRow(L("Screen recording"), Permissions.screenRecording, "Privacy_ScreenCapture")
            permissionRow(L("Accessibility (iMac keyboard and mouse)"), Permissions.accessibility, "Privacy_Accessibility")
            ButtonPair(first: SmallButton(title: L("Export diagnostics…"), symbol: "doc.zipper", action: model.exportDiagnostics),
                       second: SmallButton(title: L("Logs"), symbol: "folder", action: model.openLogs))
        }
    }

    private func permissionRow(_ title: String, _ ok: Bool, _ anchor: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(ok ? .green : .orange)
            Text(title).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !ok {
                Button(L("Open…")) { Permissions.openSettings(anchor) }.controlSize(.small)
            }
        }
    }

    // MARK: Pied : slogan, langue, version (→ À propos), quitter

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            TaglineText()
            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { model.languageSetting }, set: { model.setLanguage($0) })) {
                    Text(verbatim: "🌐  " + L("System language")).tag(L10n.systemSetting)
                    ForEach(L10n.languages.indices, id: \.self) { i in
                        Text(verbatim: L10n.languages[i].menuTitle).tag(L10n.languages[i].code)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 170)
                Spacer(minLength: 4)
                Button(action: model.toggleAbout) {
                    HStack(spacing: 3) {
                        Image(systemName: model.showAbout ? "xmark.circle" : "info.circle")
                        Text(verbatim: "v\(Link.appVersion)").monospacedDigit()
                    }
                    .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .help(L("About iMacLink"))
                Button(L("Quit"), action: model.quit).controlSize(.small)
            }
        }
    }
}

// MARK: - À propos

struct AboutView: View {
    @ObservedObject var model: HostModel

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: model.toggleAbout) {
                    HStack(spacing: 4) {
                        Image(systemName: L10n.shared.isRightToLeft ? "chevron.right" : "chevron.left")
                        Text(L("Back"))
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(.borderless)

                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "iMacLink").font(.system(size: 18, weight: .bold))
                        Text(L("Version %@", Link.appVersion)).font(.system(size: 12)).foregroundColor(.secondary)
                        Text(L("Created by %@", Changelog.author)).font(.system(size: 12, weight: .medium))
                    }
                }
                TaglineText(size: 12)
                Card {
                    ValueRow(label: "Mac", value: "iMacLink Host \(Link.appVersion)", detail: machineModel())
                    ValueRow(label: "iMac", value: model.connected ? "iMacLink Viewer \(model.session.viewer.appVersion)" : "—",
                             detail: model.viewer?.model ?? "")
                    ValueRow(label: L("Protocol"), value: "\(Link.protocolVersion)")
                    ValueRow(label: L("Languages"), value: "\(L10n.languages.count)",
                             detail: L10n.languages.map { $0.flag }.joined())
                }
                Text(L("What's new")).font(.system(size: 13, weight: .semibold))
                ForEach(Changelog.entries.indices, id: \.self) { i in
                    ChangelogBlock(entry: Changelog.entries[i])
                }
                Text(L("Open-source prototype, no warranty.") + " © \(Changelog.year) \(Changelog.author)")
                    .font(.system(size: 11)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ChangelogBlock: View {
    let entry: ChangelogEntry
    var lang = L10n.shared.code   // même raison que TaglineText
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: entry.version).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                Text(verbatim: entry.date).font(.system(size: 11)).foregroundColor(.secondary).monospacedDigit()
            }
            ForEach(Changelog.items(entry).indices, id: \.self) { j in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•").foregroundColor(brandViolet)
                    Text(Changelog.items(entry)[j]).font(.system(size: 11.5))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

// MARK: - Élément de barre de menus

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let model: HostModel
    private let session: HostSession

    init(session: HostSession, onQuit: @escaping () -> Void) {
        self.session = session
        model = HostModel(session: session)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        popover = NSPopover()
        super.init()
        model.onQuit = onQuit
        model.onLanguageChange = { [weak self] in
            self?.statusItem.button?.toolTip = Tagline.plain
        }

        let hosting = NSHostingController(rootView: PanelView(model: model))
        hosting.sizingOptions = []                 // taille fixe : jamais de redimensionnement
        popover.contentViewController = hosting
        popover.contentSize = PanelView.size
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        if let button = statusItem.button {
            let icon = Bundle.main.image(forResource: "StatusIcon")
                ?? NSImage(systemSymbolName: "display.2", accessibilityDescription: "iMacLink")
            icon?.isTemplate = true
            icon?.size = NSSize(width: 18, height: 18)
            button.image = icon
            if icon == nil { button.title = "iMac" }
            button.toolTip = Tagline.plain
            button.target = self
            button.action = #selector(StatusBarController.clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        refresh()
    }

    /// À appeler quand l'état change : icône (atténuée sans iMac) et panneau.
    func refresh() {
        statusItem.button?.appearsDisabled = !session.connected
        model.changed()
    }

    /// Message temporaire en haut du panneau (problème d'énergie, d'ouverture de session…).
    func flash(_ text: String) {
        model.flash(text)
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showQuickMenu()
            return
        }
        if popover.isShown { popover.performClose(nil) } else { showPanel() }
    }

    func showPanel() {
        guard let button = statusItem.button else { return }
        model.willOpen()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Clic droit : l'essentiel sans ouvrir le panneau.
    private func showQuickMenu() {
        let menu = NSMenu()
        let run = NSMenuItem(title: session.running ? L("Stop streaming") : L("Start streaming"),
                             action: #selector(StatusBarController.quickToggle), keyEquivalent: "")
        run.target = self
        menu.addItem(run)
        if !session.connected && !session.knownMACs.isEmpty {
            let wake = NSMenuItem(title: L("Wake the iMac"), action: #selector(StatusBarController.quickWake), keyEquivalent: "")
            wake.target = self
            menu.addItem(wake)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L("Quit iMacLink"), action: #selector(StatusBarController.quickQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func quickToggle() { model.toggleRun() }
    @objc private func quickWake() { model.wakeIMac() }
    @objc private func quickQuit() { model.quit() }

    func popoverDidClose(_ notification: Notification) {
        model.didClose()
    }
}
