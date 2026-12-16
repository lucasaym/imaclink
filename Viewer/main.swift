// iMacLink Viewer — récepteur plein écran sur l'iMac.
//
// Files d'exécution :
//   main        : fenêtre, curseur, énergie, état de la session, réglages, clavier/souris de l'iMac
//   netQueue    : réception des messages du Mac (connexions courantes)
//   renderQueue : application des images (BC7/BC1/HEVC) et affichage

import AppKit
import Network
import QuartzCore

final class FullscreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class MetalView: NSView {
    var cursor: NSCursor = .arrow
    var onKey: ((NSEvent) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    let metalLayer = CAMetalLayer()
    override func makeBackingLayer() -> CALayer { metalLayer }

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { onKey?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }
    func updateDrawableSize() {
        let s = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        metalLayer.contentsScale = s
        metalLayer.drawableSize = CGSize(width: bounds.width * s, height: bounds.height * s)
    }
}

final class ViewerController {
    private let window: FullscreenWindow
    private let view: MetalView
    private let renderer: Renderer
    private let waitingView: WaitingView
    private let statsLabel = NSTextField(labelWithString: "")
    private let settings = ViewerSettings.shared
    private let power = ViewerPower()
    private let audio = AudioPlayer()
    private let decoder = HEVCDecoder()            // renderQueue uniquement
    let settingsWindow = SettingsWindowController()

    private let netQueue = DispatchQueue(label: "imaclink.viewer.net", qos: .userInteractive)
    private let renderQueue = DispatchQueue(label: "imaclink.viewer.render", qos: .userInteractive)
    private var listener: NWListener?              // main
    private var listenerRetry: DispatchWorkItem?   // main
    // netQueue uniquement :
    private var video: NWConnection?
    private var control: NWConnection?
    // renderQueue uniquement :
    private var lastKeyRequest: CFAbsoluteTime = 0

    private let pixelWidth: Int, pixelHeight: Int, scale: CGFloat
    private let displayID: CGDirectDisplayID
    private let meter = RateMeter()
    private let lastTiles = Locked(0)
    private let lastHeard = Locked<CFAbsoluteTime>(0)
    private let processingMs = Locked<Double>(0)
    private let codecLabel = Locked("—")
    private let streamingFlag = Locked(false)

    // main uniquement :
    private var connected = false
    private var streaming = false
    private var hostDisplayAsleep = false
    private var disconnectedSince = CFAbsoluteTimeGetCurrent()
    private var blanked = false
    private var lastBye: ByeReason?
    private var cursorHidden = false
    private var remoteCursor: NSCursor = .arrow
    private let blankCursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)
    private var observers: [NSObjectProtocol] = []

    // Réglages pilotés par le Mac, clavier et souris (main uniquement) :
    private var forwardInput = false              // le clavier et la souris de l'iMac pilotent le Mac
    private var hostDrawsCursor = false           // le curseur est dans la vidéo (curseur natif coupé sur le Mac)
    private var lastLocalPointer: CFAbsoluteTime = 0
    private var inputMonitor: Any?
    private var lastSentState: ViewerState?
    private var energy = ViewerPower.EnergyStatus()
    private var macAddresses: [String] = []
    private var wiredNames: [String]?             // nil = pas encore connu
    private var waitingKey = ""                   // texte d'attente (phrase anglaise) et ses variables,
    private var waitingArgs: [String] = []        // retraduit si la langue change
    private var waitingBusy = false
    private var pathMonitor: NWPathMonitor?

    init() throws {
        guard let screen = NSScreen.main else { throw NSError(domain: "iMacLink", code: 3) }
        let s = screen.backingScaleFactor
        let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let w = FullscreenWindow(contentRect: screen.frame, styleMask: .borderless,
                                 backing: .buffered, defer: false)
        let v = MetalView(frame: NSRect(origin: .zero, size: screen.frame.size))
        let r = try Renderer(layer: v.metalLayer)
        let wv = WaitingView(frame: NSRect(origin: .zero, size: screen.frame.size))

        scale = s
        pixelWidth = Int(screen.frame.width * s)
        pixelHeight = Int(screen.frame.height * s)
        displayID = CGDirectDisplayID(num?.uint32Value ?? CGMainDisplayID())
        window = w
        view = v
        renderer = r
        waitingView = wv
        renderer.renderQueue = renderQueue   // pour redessiner quand une surface se libère

        window.setFrame(screen.frame, display: true)
        window.backgroundColor = .black
        window.isOpaque = true
        window.collectionBehavior = [.fullScreenPrimary, .canJoinAllSpaces]
        window.acceptsMouseMovedEvents = true
        window.contentView = view

        waitingView.autoresizingMask = [.width, .height]
        view.addSubview(waitingView)

        statsLabel.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        statsLabel.textColor = .white
        statsLabel.drawsBackground = true
        statsLabel.backgroundColor = NSColor.black.withAlphaComponent(0.6)
        statsLabel.frame = NSRect(x: 20, y: screen.frame.height - 60, width: 1100, height: 26)
        statsLabel.isHidden = !ViewerSettings.shared.showStats
        view.addSubview(statsLabel)

        view.onKey = { [weak self] e in self?.handleKey(e) }
    }

    var capabilities: ViewerCaps {
        var c: ViewerCaps = [.bc7, .bc1, .displaySleep, .remoteSettings, .input]
        if HEVCDecoder.hardwareSupported { c.insert(.hevc) }
        if settings.audioEnabled { c.insert(.audio) }
        return c
    }

    func start() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        view.updateDrawableSize()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        setWaiting("Waiting for the Mac…\n\nConnect both Macs with an Ethernet or Thunderbolt cable,\nthen open “iMacLink Host” on the main Mac.")
        renderQueue.async { self.renderer.clear() }
        audio.targetMs = settings.audioBufferMs
        settings.onChange = { [weak self] key in
            DispatchQueue.main.async { self?.settingChanged(key) }
        }
        updatePower()
        startListener()

        let health = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkHealth() }
        RunLoop.main.add(health, forMode: .common)
        let stats = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.updateStats() }
        RunLoop.main.add(stats, forMode: .common)
        // Luminosité changée sur l'iMac (touches F1/F2) : le Mac suit.
        let state = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.pollState() }
        RunLoop.main.add(state, forMode: .common)

        installInputMonitor()
        startPathMonitor()
        refreshSystemInfo()

        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            log("iMac : réveil")
            if !self.connected { self.restartListener(after: 1) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                object: window, queue: .main) { [weak self] _ in
            // Réglages ouverts, dialogue système… : rien ne doit rester enfoncé côté Mac.
            guard let self = self, self.forwardInput else { return }
            self.sendInput(InputKind.releaseAll, ByteWriter())
        })
        log("viewer prêt : \(pixelWidth)×\(pixelHeight) @\(scale)x, capacités \(capabilities.rawValue)")
    }

    func shutdown() {
        power.releaseAll()
        audio.stop()
        log("viewer : fermeture")
    }

    // MARK: Réseau

    private func startListener() {
        listenerRetry?.cancel(); listenerRetry = nil
        listener?.cancel(); listener = nil
        let wired = settings.wiredOnly
        do {
            let params = Link.tcpParameters(allowWiFi: !wired)
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Link.port)!)
            l.service = NWListener.Service(name: Host.current().localizedName ?? "iMac", type: Link.serviceType)
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    log("écoute sur le port \(Link.port) (\(wired ? "câble uniquement" : "câble et Wi-Fi"))")
                case .failed(let err):
                    log("écoute : échec \(err)")
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if !self.connected { self.setWaiting("Network error: %@\nRetrying…", args: [err.localizedDescription]) }
                        self.restartListener(after: 2)
                    }
                default:
                    break
                }
            }
            l.start(queue: netQueue)
            listener = l
        } catch {
            log("écoute impossible : \(error.localizedDescription)")
            setWaiting("Cannot listen on port %@: %@", args: [String(Link.port), error.localizedDescription])
            restartListener(after: 3)
        }
    }

    private func restartListener(after delay: Double) {
        listenerRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.startListener() }
        listenerRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// netQueue
    private func accept(_ conn: NWConnection) {
        var channel: UInt32?
        conn.start(queue: netQueue)
        conn.readMessages({ [weak self] type, body in
            guard let self = self else { return }
            self.lastHeard.set(CFAbsoluteTimeGetCurrent())
            guard let ch = channel else {
                guard type == .channel, body.count >= 4 else { conn.cancel(); return }
                let c = body.u32(at: 0)
                channel = c
                if c == 0 { self.attachVideo(conn) } else { self.attachControl(conn) }
                return
            }
            if ch == 0 { self.handleVideo(type, body, conn) } else { self.handleControl(type, body, conn) }
        }, onClose: { [weak self] in
            self?.closed(conn)
        })
    }

    /// netQueue
    private func attachVideo(_ conn: NWConnection) {
        if let old = video, old !== conn {
            log("nouvelle connexion du Mac : l'ancienne session est remplacée")
            old.cancel()
        }
        video = conn
        lastHeard.set(CFAbsoluteTimeGetCurrent())
        streamingFlag.set(false)
        var w = ByteWriter()
        w.u32(Link.protocolVersion)
        w.u32(UInt32(pixelWidth)); w.u32(UInt32(pixelHeight))
        w.f32(Float(scale))
        w.u32(capabilities.rawValue)
        w.string(Host.current().localizedName ?? "iMac")
        w.string(Link.appVersion)
        conn.sendMessage(.hello, w.data)
        renderQueue.async { self.decoder.reset() }
        let remote = conn.currentPath?.remoteEndpoint.map { "\($0)" } ?? "?"
        let iface = conn.currentPath?.availableInterfaces.first?.name ?? "?"
        log("connexion du Mac : \(remote) via \(iface)")
        DispatchQueue.main.async { self.sessionStarted() }
    }

    /// netQueue
    private func attachControl(_ conn: NWConnection) {
        if let old = control, old !== conn { old.cancel() }
        control = conn
        DispatchQueue.main.async { self.sendState() }
    }

    /// netQueue
    private func closed(_ conn: NWConnection) {
        conn.cancel()
        if conn === control { control = nil }
        if conn === video {
            video = nil
            control?.cancel(); control = nil
            renderQueue.async {
                self.renderer.clear()
                self.decoder.reset()
            }
            DispatchQueue.main.async { self.sessionEnded(reason: "connexion fermée") }
        }
    }

    /// netQueue
    private func handleVideo(_ type: MsgType, _ body: Data, _ conn: NWConnection) {
        switch type {
        case .config where body.count >= 20:
            guard let codec = Codec(rawValue: body.u32(at: 0)) else { return }
            let cw = Int(body.u32(at: 4)), ch = Int(body.u32(at: 8))
            let tw = Int(body.u32(at: 12)), th = Int(body.u32(at: 16))
            codecLabel.set(codec.label)
            log("config : \(codec.label) \(cw)×\(ch)")
            renderQueue.async {
                self.renderer.configure(codec: codec, contentW: cw, contentH: ch, texW: tw, texH: th)
                if codec != .hevc { self.decoder.reset() }
            }
        case .frame where body.count >= 8:
            let frameId = body.u32(at: 0)
            let t0 = CFAbsoluteTimeGetCurrent()   // dès la réception : l'attente dans la file compte aussi
            renderQueue.async {
                guard let n = self.renderer.applyFrame(body) else {
                    self.sendAck(frameId, ms: 0, conn)
                    return
                }
                self.meter.add(bytes: body.count)
                self.lastTiles.set(n)
                self.renderer.draw {
                    let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                    self.processingMs.set(ms)
                    self.sendAck(frameId, ms: ms, conn)
                }
                self.frameShown()
            }
        case .hevcFrame where body.count >= 12:
            let frameId = body.u32(at: 0)
            let t0 = CFAbsoluteTimeGetCurrent()
            renderQueue.async {
                switch self.decoder.decode(body) {
                case .frame(let pb):
                    guard self.renderer.setVideoFrame(pb) else { self.sendAck(frameId, ms: 0, conn); return }
                    self.meter.add(bytes: body.count)
                    self.renderer.draw {
                        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                        self.processingMs.set(ms)
                        self.sendAck(frameId, ms: ms, conn)
                    }
                    self.frameShown()
                case .needKeyframe:
                    let now = CFAbsoluteTimeGetCurrent()
                    if now - self.lastKeyRequest > 0.5 {
                        self.lastKeyRequest = now
                        conn.sendMessage(.keyframeRequest)
                    }
                    self.sendAck(frameId, ms: 0, conn)
                case .skipped:
                    self.sendAck(frameId, ms: 0, conn)
                }
            }
        default:
            break
        }
    }

    private func sendAck(_ frameId: UInt32, ms: Double, _ conn: NWConnection) {
        var w = ByteWriter(capacity: 8)
        w.u32(frameId); w.f32(Float(ms))
        conn.sendMessage(.ack, w.data)
    }

    private func frameShown() {
        if !streamingFlag.get() {
            streamingFlag.set(true)
            DispatchQueue.main.async { self.beginStreaming() }
        }
    }

    /// netQueue
    private func handleControl(_ type: MsgType, _ body: Data, _ conn: NWConnection) {
        switch type {
        case .ping:
            conn.sendMessage(.pong, body)
        case .cursorPos where body.count >= 12:
            let x = CGFloat(body.f32(at: 0)), y = CGFloat(body.f32(at: 4))
            let visible = body.u32(at: 8) != 0
            DispatchQueue.main.async { self.moveCursor(x: x, y: y, visible: visible) }
        case .cursorImage where body.count > 16:
            let w = CGFloat(body.f32(at: 0)), h = CGFloat(body.f32(at: 4))
            let hx = CGFloat(body.f32(at: 8)), hy = CGFloat(body.f32(at: 12))
            let png = body.subdata(in: (body.startIndex + 16)..<body.endIndex)
            DispatchQueue.main.async { self.setCursorImage(png, size: NSSize(width: w, height: h), hot: NSPoint(x: hx, y: hy)) }
        case .audioFormat where body.count >= 12:
            let rate = body.f64(at: 0)
            DispatchQueue.main.async {
                guard self.settings.audioEnabled else { return }
                self.audio.targetMs = self.settings.audioBufferMs
                self.audio.configure(sampleRate: rate)
            }
        case .audioData where body.count >= 4:
            let frames = Int(body.u32(at: 0))
            audio.push(body.subdata(in: (body.startIndex + 4)..<body.endIndex), frames: frames)
        case .volume where body.count >= 8:
            let v = body.f32(at: 0), muted = body.u32(at: 4) != 0
            DispatchQueue.main.async { self.audio.setVolume(v, muted: muted) }
        case .displaySleep where body.count >= 4:
            let asleep = body.u32(at: 0) == 1
            DispatchQueue.main.async { self.hostDisplayChanged(asleep: asleep) }
        case .logRequest:
            let text = Log.shared.tail(maxBytes: 2 * 1024 * 1024)
            conn.sendMessage(.logData, Data(text.utf8))
        case .bye where body.count >= 4:
            let reason = ByeReason(rawValue: body.u32(at: 0))
            log("au revoir du Mac : \(reason.map { "\($0)" } ?? "?")")
            DispatchQueue.main.async { self.lastBye = reason }
        case .viewerCommand:
            guard let cmd = JSONWire.decode(ViewerCommand.self, body) else {
                log("ordre du Mac illisible (\(body.count) octets)")
                return
            }
            DispatchQueue.main.async { self.apply(cmd) }
        default:
            break
        }
    }

    // MARK: Session (main)

    private func sessionStarted() {
        connected = true
        blanked = false
        hostDisplayAsleep = false
        lastBye = nil
        power.wakeDisplay(reason: "connexion du Mac")
        updatePower()
        setWaiting("Connected, starting the picture…", busy: true)
        sendState()
        refreshSystemInfo() // énergie (pmset) relue à chaque connexion, puis renvoyée au Mac
    }

    private func beginStreaming() {
        guard connected else { return }
        streaming = true
        waitingView.fadeOut()
        applyCursorMode()
    }

    private func sessionEnded(reason: String) {
        let wasStreaming = streaming
        connected = false
        streaming = false
        streamingFlag.set(false)
        hostDisplayAsleep = false
        disconnectedSince = CFAbsoluteTimeGetCurrent()
        audio.stop()
        if cursorHidden { NSCursor.unhide(); cursorHidden = false }
        forwardInput = false
        hostDrawsCursor = false
        remoteCursor = .arrow
        applyCursorMode()
        NSCursor.arrow.set()

        switch lastBye {
        case .some(.sleeping):
            setWaiting("The Mac is asleep.\n\nThe picture will come back by itself when it wakes up.")
            if settings.sleepDisplayWithHost {
                blanked = true
                power.sleepDisplay(reason: "le Mac est en veille")
            }
        case .some(.stopped):
            setWaiting("Streaming stopped on the Mac.\n\nWaiting for a new connection…")
        case .some(.quitting):
            setWaiting("iMacLink Host was closed on the Mac.\n\nWaiting for a new connection…")
        case .some(.reconfiguring):
            setWaiting("Settings changed on the Mac, reconnecting…", busy: true)
        case .none:
            if wasStreaming {
                setWaiting("Connection lost.\n\nReconnecting as soon as the Mac is back…", busy: true)
            } else {
                setWaiting("Waiting for the Mac…")
            }
        }
        log("session terminée : \(reason)\(lastBye.map { " (\($0))" } ?? "")")
        lastBye = nil
        updatePower()
    }

    private func hostDisplayChanged(asleep: Bool) {
        hostDisplayAsleep = asleep
        updatePower()
        if asleep {
            if settings.sleepDisplayWithHost { power.sleepDisplay(reason: "l'écran du Mac s'est éteint") }
        } else {
            power.wakeDisplay(reason: "l'écran du Mac s'est rallumé")
        }
    }

    /// caffeinate côté iMac : système éveillé selon le réglage, écran allumé tant qu'il affiche le Mac.
    private func updatePower() {
        let keepSystem: Bool
        switch settings.keepAwake {
        case .always: keepSystem = true
        case .whileConnected: keepSystem = connected
        case .never: keepSystem = false
        }
        let keepDisplay = connected && !(hostDisplayAsleep && settings.sleepDisplayWithHost)
        power.update(keepSystemAwake: keepSystem, keepDisplayAwake: keepDisplay)
    }

    private func checkHealth() {
        let now = CFAbsoluteTimeGetCurrent()
        if connected {
            let timeout = Double(settings.timeoutSeconds)
            if now - lastHeard.get() > timeout {
                log("plus de nouvelles du Mac depuis \(Int(timeout)) s : session fermée")
                netQueue.async {
                    if let v = self.video { self.closed(v) }
                }
            }
        } else if !blanked, settings.blankAfterMinutes > 0,
                  now - disconnectedSince > Double(settings.blankAfterMinutes * 60) {
            blanked = true
            power.sleepDisplay(reason: "aucune connexion depuis \(settings.blankAfterMinutes) min")
        }
    }

    private func settingChanged(_ key: String) {
        switch key {
        case "wiredOnly":
            startListener()
        case "keepAwake", "sleepDisplayWithHost":
            updatePower()
        case "audioEnabled":
            if !settings.audioEnabled { audio.stop() }
            log("son : \(settings.audioEnabled ? "activé" : "désactivé")")
        case "audioBufferMs":
            audio.targetMs = settings.audioBufferMs
        case "showStats":
            statsLabel.isHidden = !settings.showStats
            updateStats()
        case "language", "hostLanguage":
            applyLanguage()
            if key == "hostLanguage" { return } // rien de nouveau à dire au Mac
        default:
            break
        }
        sendState()
    }

    // MARK: Réglages pilotés depuis le Mac (main)

    private func currentState() -> ViewerState {
        var st = ViewerState()
        st.keepAwake = settings.keepAwake.rawValue
        st.sleepDisplayWithHost = settings.sleepDisplayWithHost
        st.blankAfterMinutes = settings.blankAfterMinutes
        st.audioEnabled = settings.audioEnabled
        st.audioBufferMs = settings.audioBufferMs
        st.wiredOnly = settings.wiredOnly
        st.timeoutSeconds = settings.timeoutSeconds
        st.showStats = settings.showStats
        st.launchAtLogin = ViewerPower.launchAtLogin
        st.brightness = Brightness.get(displayID) ?? -1
        st.energySleepMinutes = energy.sleepMinutes ?? -1
        st.wakeOnNetwork = energy.wakeOnNetwork
        st.autoRestart = energy.autoRestart
        st.macAddresses = macAddresses
        st.model = machineModel()
        st.osVersion = ViewerSystem.osVersion
        return st
    }

    /// Envoie l'état de l'iMac au Mac (connexion, changement de réglage, luminosité modifiée).
    private func sendState() {
        guard connected else { return }
        let st = currentState()
        lastSentState = st
        let data = JSONWire.encode(st)
        netQueue.async { self.control?.sendMessage(.viewerState, data) }
    }

    private func pollState() {
        guard connected, let last = lastSentState else { return }
        if let b = Brightness.get(displayID), abs(b - last.brightness) > 0.01 { sendState() }
    }

    /// pmset -g et networksetup prennent quelques dizaines de ms : hors du fil principal.
    private func refreshSystemInfo() {
        DispatchQueue.global(qos: .utility).async {
            let e = ViewerPower.energyStatus()
            let macs = ViewerSystem.wiredMACAddresses()
            DispatchQueue.main.async {
                self.energy = e
                self.macAddresses = macs
                self.sendState()
            }
        }
    }

    private func apply(_ cmd: ViewerCommand) {
        log("ordre du Mac : \(cmd.key)\(cmd.int.map { " \($0)" } ?? "")\(cmd.bool.map { " \($0)" } ?? "")")
        switch cmd.key {
        case "keepAwake":
            if let v = cmd.int, let k = KeepAwake(rawValue: v) { settings.keepAwake = k }
        case "sleepDisplayWithHost":
            if let b = cmd.bool { settings.sleepDisplayWithHost = b }
        case "blankAfterMinutes":
            if let v = cmd.int { settings.blankAfterMinutes = v }
        case "audioEnabled":
            if let b = cmd.bool { settings.audioEnabled = b }
        case "audioBufferMs":
            if let v = cmd.int { settings.audioBufferMs = v }
        case "wiredOnly":
            if let b = cmd.bool { settings.wiredOnly = b }
        case "timeoutSeconds":
            if let v = cmd.int { settings.timeoutSeconds = v }
        case "showStats":
            if let b = cmd.bool { settings.showStats = b }
        case "launchAtLogin":
            if let b = cmd.bool, let err = ViewerPower.setLaunchAtLogin(b) { log("lancement automatique : \(err)") }
            sendState()
        case "brightness":
            // Pas d'écho : le curseur du Mac est la référence pendant qu'on le fait glisser.
            if let d = cmd.double, Brightness.set(displayID, d) { lastSentState?.brightness = d }
        case "applyEnergy":
            // La demande de mot de passe administrateur s'affiche sur l'iMac.
            if cursorHidden { NSCursor.unhide(); cursorHidden = false }
            if let err = ViewerPower.applyRecommendedEnergy() { log("énergie : \(err)") }
            refreshSystemInfo()
        case "sleepDisplay":
            power.sleepDisplay(reason: "demandé depuis le Mac")
        case "relaunch":
            ViewerSystem.relaunch()
        case "forwardInput":
            forwardInput = cmd.bool ?? false
            log("clavier et souris de l'iMac → Mac : \(forwardInput ? "activé" : "désactivé")")
            applyCursorMode()
        case "localCursor":
            hostDrawsCursor = !(cmd.bool ?? true)
            applyCursorMode()
        case "language":
            // Retenue même si l'iMac a sa propre langue : elle servira s'il repasse en « comme le Mac ».
            if let code = cmd.string, settings.hostLanguage != code { settings.hostLanguage = code }
        default:
            log("ordre du Mac inconnu : \(cmd.key)")
        }
    }

    // MARK: Clavier et souris de l'iMac → Mac (main)

    private func installInputMonitor() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged, .mouseMoved,
                                           .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                           .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                           .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self = self else { return event }
            return self.handleLocalEvent(event)
        }
    }

    /// Renvoie nil quand l'évènement part au Mac (l'iMac ne le traite pas).
    private func handleLocalEvent(_ e: NSEvent) -> NSEvent? {
        // ⌃⌥⌘ + touche : toujours pour l'iMac, même quand son clavier pilote le Mac.
        if e.type == .keyDown {
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if f.contains([.control, .option, .command]) {
                let key = (e.charactersIgnoringModifiers ?? "").lowercased()
                switch key {
                case "q": NSApp.terminate(nil); return nil
                case ",": settingsWindow.show(); return nil
                case "i": settings.showStats.toggle(); return nil
                default: break
                }
            }
        }
        guard forwardInput, streaming, e.window === window, NSApp.keyWindow === window else { return e }

        var w = ByteWriter(capacity: 28)
        let kind: InputKind
        switch e.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            lastLocalPointer = CFAbsoluteTimeGetCurrent()
            kind = .mouseMove
            let p = normalized(e)
            w.f32(p.x); w.f32(p.y)
            let pressed = NSEvent.pressedMouseButtons
            var held: UInt32 = 0
            if pressed & 1 != 0 { held |= 1 }
            if pressed & 2 != 0 { held |= 2 }
            if pressed & ~3 != 0 { held |= 4 }
            w.u32(held)
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            lastLocalPointer = CFAbsoluteTimeGetCurrent()
            kind = .mouseButton
            let p = normalized(e)
            w.f32(p.x); w.f32(p.y)
            let button: UInt32
            switch e.type {
            case .leftMouseDown, .leftMouseUp: button = 0
            case .rightMouseDown, .rightMouseUp: button = 1
            default: button = 2
            }
            let down = e.type == .leftMouseDown || e.type == .rightMouseDown || e.type == .otherMouseDown
            w.u32(button)
            w.u32(down ? 1 : 0)
            w.u32(UInt32(max(1, e.clickCount)))
        case .scrollWheel:
            kind = .scroll
            w.f32(Float(e.scrollingDeltaX)); w.f32(Float(e.scrollingDeltaY))
            w.u32(e.hasPreciseScrollingDeltas ? 1 : 0)
            w.u32(UInt32(truncatingIfNeeded: e.phase.rawValue))
            w.u32(UInt32(truncatingIfNeeded: e.momentumPhase.rawValue))
        case .keyDown, .keyUp:
            kind = .key
            w.u32(UInt32(e.keyCode))
            w.u32(e.type == .keyDown ? 1 : 0)
            w.u32(modifierBits(e))
            w.u32(e.type == .keyDown && e.isARepeat ? 1 : 0)
        case .flagsChanged:
            kind = .flags
            w.u32(UInt32(e.keyCode))
            w.u32(modifierBits(e))
        default:
            return e
        }
        sendInput(kind, w)
        return nil
    }

    /// Mêmes bits que CGEventFlags (modificateurs + côté gauche/droit).
    private func modifierBits(_ e: NSEvent) -> UInt32 {
        UInt32(truncatingIfNeeded: e.modifierFlags.rawValue & 0x00FF_FFFF)
    }

    /// Position dans l'écran de l'iMac, 0…1, origine en haut à gauche.
    private func normalized(_ e: NSEvent) -> (x: Float, y: Float) {
        let size = window.frame.size
        guard size.width > 0, size.height > 0 else { return (0, 0) }
        let loc = e.locationInWindow
        let x = min(max(loc.x / size.width, 0), 1)
        let y = min(max(1 - loc.y / size.height, 0), 1)
        return (Float(x), Float(y))
    }

    private func sendInput(_ kind: InputKind, _ fields: ByteWriter) {
        var w = ByteWriter(capacity: fields.data.count + 4)
        w.u32(kind.rawValue)
        w.bytes(fields.data)
        let data = w.data
        netQueue.async { self.control?.sendMessage(.input, data) }
    }

    /// Curseur de l'iMac : celui du Mac (forme envoyée par le Mac), ou invisible si le Mac le dessine
    /// déjà dans la vidéo, ou la flèche hors diffusion.
    private func applyCursorMode() {
        if !streaming {
            view.cursor = .arrow
        } else if hostDrawsCursor {
            view.cursor = blankCursor
        } else {
            view.cursor = remoteCursor
        }
        window.invalidateCursorRects(for: view)
        if !cursorHidden { view.cursor.set() }
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let wired = path.availableInterfaces.filter { $0.type == .wiredEthernet || $0.name.hasPrefix("bridge") }
            let names = wired.map { $0.name }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.wiredNames = names
                self.updateFooter()
            }
        }
        monitor.start(queue: netQueue)
        pathMonitor = monitor
    }

    private func updateFooter() {
        let cable: String
        if let names = wiredNames {
            cable = names.isEmpty ? L("no cable detected") : L("cable: %@", names.joined(separator: ", "))
        } else {
            cable = L("cable: %@", "?")
        }
        waitingView.setFooter("\(ViewerSystem.computerName) · iMacLink Viewer \(Link.appVersion) · \(cable)")
    }

    // MARK: Curseur (main)

    private func moveCursor(x: CGFloat, y: CGFloat, visible: Bool) {
        guard streaming else { return }
        if visible {
            if cursorHidden { NSCursor.unhide(); cursorHidden = false; view.cursor.set() }
            // La souris de l'iMac vient de bouger : son curseur est déjà au bon endroit, et le replacer
            // sur la position renvoyée par le Mac (quelques ms plus ancienne) le ferait trembler.
            if forwardInput && CFAbsoluteTimeGetCurrent() - lastLocalPointer < 0.35 { return }
            let b = CGDisplayBounds(displayID)
            CGWarpMouseCursorPosition(CGPoint(x: b.minX + x * b.width, y: b.minY + y * b.height))
        } else if !cursorHidden {
            NSCursor.hide(); cursorHidden = true
        }
    }

    private func setCursorImage(_ png: Data, size: NSSize, hot: NSPoint) {
        guard let img = NSImage(data: png) else { return }
        img.size = size
        remoteCursor = NSCursor(image: img, hotSpot: hot)
        applyCursorMode()
    }

    // MARK: Affichage (main)

    private var shortcutsHint: String {
        L("⌘, settings  ·  i statistics  ·  ⌘Q quit  ·  ⌃⌥⌘ + the same key when the iMac's keyboard controls the Mac")
    }

    /// `key` = phrase anglaise, traduite ici et retraduite si la langue change.
    private func setWaiting(_ key: String, args: [String] = [], busy: Bool = false) {
        waitingKey = key
        waitingArgs = args
        waitingBusy = busy
        waitingView.show(Lv(key, args), busy: busy, hint: shortcutsHint)
        updateFooter()
    }

    /// Nouvelle langue (choisie sur le Mac ou dans les réglages de l'iMac) : tout ce qui est affiché suit.
    func applyLanguage() {
        let before = L10n.shared.code
        L10n.shared.use(settings.effectiveLanguage)
        guard L10n.shared.code != before else { return }
        log("langue : \(L10n.shared.code)")
        waitingView.refreshTagline()
        if !waitingKey.isEmpty, !waitingView.isHidden {
            waitingView.show(Lv(waitingKey, waitingArgs), busy: waitingBusy, hint: shortcutsHint)
        }
        updateFooter()
        updateStats()
        if settingsWindow.isVisible { settingsWindow.show() }
        (NSApp.delegate as? AppDelegate)?.buildMenu()
    }

    private func updateStats() {
        let (fps, mbps) = meter.sample()
        guard !statsLabel.isHidden else { return }
        let audioMs = audio.bufferedMs
        statsLabel.stringValue = " " + L("%@ · %@ · %@ fps · %@ Mbit/s · %@ tiles · iMac %@ ms · sound %@ ms  (i to hide)",
                                         codecLabel.get(), "\(pixelWidth)×\(pixelHeight)",
                                         String(format: "%.0f", fps), String(format: "%.0f", mbps), String(lastTiles.get()),
                                         String(format: "%.1f", processingMs.get()), String(format: "%.0f", audioMs)) + " "
    }

    private func handleKey(_ e: NSEvent) {
        let key = e.charactersIgnoringModifiers ?? ""
        if e.modifierFlags.contains(.command) {
            if key == "q" { NSApp.terminate(nil) }
            if key == "," { settingsWindow.show() }
        } else if key == "i" {
            settings.showStats.toggle()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: ViewerController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.shared.setup(role: "Viewer")

        // Une seule instance (le lancement automatique peut croiser un lancement à la main).
        if let id = Bundle.main.bundleIdentifier {
            let me = ProcessInfo.processInfo.processIdentifier
            if let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { $0.processIdentifier != me }) {
                log("déjà lancé (pid \(other.processIdentifier)) : on lui laisse la main")
                other.activate(options: [])
                exit(0)
            }
        }

        L10n.shared.use(ViewerSettings.shared.effectiveLanguage)
        buildMenu()

        do {
            let c = try ViewerController()
            controller = c
            c.start()
        } catch {
            log("démarrage impossible : \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText = L("iMacLink Viewer can't start")
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    /// Menu minimal : ⌘Q et ⌘, fonctionnent même barre de menus masquée.
    func buildMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: L("About iMacLink Viewer"), action: #selector(AppDelegate.showAbout), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: L("Settings…"), action: #selector(AppDelegate.openSettings), keyEquivalent: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: L("Quit iMacLink Viewer"),
                                   action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }

    @objc func openSettings() { controller?.settingsWindow.show() }

    @objc func showAbout() { AboutPanel.show() }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
