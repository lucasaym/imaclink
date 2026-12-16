// Session Host : découverte de l'iMac, écran virtuel, capture, encodage adaptatif, son,
// veille/réveil et reconnexion, réglages de l'iMac à distance, clavier et souris de l'iMac,
// réveil de l'iMac par le réseau.
//
// Files d'exécution :
//   main        : état de la session (connexions, écran virtuel, capture, minuteries)
//   netQueue    : réception des messages de l'iMac
//   captureQueue: images de ScreenCaptureKit
//   pipeQueue   : encodage et envoi des images (BC7/BC1/HEVC), réglage automatique

import AppKit
import Network
import ScreenCaptureKit
import CoreMedia

enum ViewerPosition: Int, CaseIterable {
    case manual = 0, left, right, above, below

    var label: String {
        switch self {
        case .manual: return "Comme dans Réglages › Moniteurs"
        case .left: return "À gauche du Mac"
        case .right: return "À droite du Mac"
        case .above: return "Au-dessus du Mac"
        case .below: return "En dessous du Mac"
        }
    }
}

struct HostOptions {
    var mirror = false            // false = écran étendu (virtuel), true = recopie de l'écran principal
    var localCursor = true        // curseur natif de l'iMac (latence nulle) plutôt que dans la vidéo
    var lz4 = true                // compression LZ4 des tuiles BC7/BC1
    var allowWiFi = false
    var audio = true              // son du Mac sur l'iMac
    var muteMacSpeakers = true    // et pas sur les haut-parleurs du Mac
    var quality = "auto"          // "auto" ou la clé d'un palier (ex. "BC7-60")
    var position: ViewerPosition = .manual
    var displayName = "iMac 5K"
    var forwardInput = false      // le clavier et la souris de l'iMac pilotent le Mac
    var wakeIMac = true           // réveiller l'iMac par le réseau s'il ne répond pas
    var manualAddress: String?    // ex. "169.254.12.34" si la découverte échoue

    static func load() -> HostOptions {
        let d = UserDefaults.standard
        var o = HostOptions()
        o.mirror = d.bool(forKey: "mirror")
        o.localCursor = d.object(forKey: "localCursor") as? Bool ?? true
        o.lz4 = d.object(forKey: "lz4") as? Bool ?? true
        o.allowWiFi = d.bool(forKey: "allowWiFi")
        o.audio = d.object(forKey: "audio") as? Bool ?? true
        o.muteMacSpeakers = d.object(forKey: "muteMacSpeakers") as? Bool ?? true
        o.quality = d.string(forKey: "quality") ?? "auto"
        o.position = ViewerPosition(rawValue: d.integer(forKey: "position")) ?? .manual
        o.displayName = d.string(forKey: "displayName") ?? "iMac 5K"
        o.forwardInput = d.bool(forKey: "forwardInput")
        o.wakeIMac = d.object(forKey: "wakeIMac") as? Bool ?? true
        o.manualAddress = d.string(forKey: "viewerAddress")
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--viewer"), i + 1 < args.count { o.manualAddress = args[i + 1] }
        return o
    }

    func save() {
        let d = UserDefaults.standard
        d.set(mirror, forKey: "mirror")
        d.set(localCursor, forKey: "localCursor")
        d.set(lz4, forKey: "lz4")
        d.set(allowWiFi, forKey: "allowWiFi")
        d.set(audio, forKey: "audio")
        d.set(muteMacSpeakers, forKey: "muteMacSpeakers")
        d.set(quality, forKey: "quality")
        d.set(position.rawValue, forKey: "position")
        d.set(displayName, forKey: "displayName")
        d.set(forwardInput, forKey: "forwardInput")
        d.set(wakeIMac, forKey: "wakeIMac")
    }
}

struct HostStats {
    var fps = 0.0, mbps = 0.0, latencyMs = 0.0, pingMs = 0.0, capacity = 0.0
}

struct ViewerInfo {
    var name = "iMac"
    var appVersion = "?"
    var caps: ViewerCaps = []
    var pxW = 0, pxH = 0
    var scale: CGFloat = 2
}

final class HostSession: NSObject, SCStreamOutput, SCStreamDelegate {
    var options = HostOptions.load()
    var onStatus: ((String) -> Void)?
    var onStats: ((String) -> Void)?
    var onStateChange: (() -> Void)?

    private(set) var running = false
    private(set) var connected = false          // hello reçu, diffusion en cours
    private(set) var viewer = ViewerInfo()
    private(set) var link = LinkInfo()
    /// Palier affiché (nil tant que rien n'est diffusé) et s'il est choisi automatiquement.
    private(set) var currentRung: Rung?
    private(set) var rungAutomatic = true
    /// Dernier état, gardé en clé + variables pour être retraduit si la langue change.
    private var statusKey = "…"
    private var statusArgs: [String] = []
    private(set) var lastDecision = ""
    private(set) var stats = HostStats()
    /// Dernier état connu de l'iMac (réglages, luminosité, énergie). Gardé après une déconnexion.
    private(set) var viewerState: ViewerState?

    // --- état « session » (main) ---
    private var browser: NWBrowser?
    private var video: NWConnection?
    private var control: NWConnection?
    private var stream: SCStream?
    private var streamStartedAt: CFAbsoluteTime = 0
    private var virtualDisplay: CGVirtualDisplay?
    private var virtualW = 0, virtualH = 0
    private var displayReleaseWork: DispatchWorkItem?
    private var targetDisplayID: CGDirectDisplayID = 0
    private var capW = 0, capH = 0
    private var cursor: CursorTracker?
    private var audioTap: AnyObject?
    private let volumeWatcher = VolumeWatcher()
    private var token = 0
    private var statsTimer: Timer?
    private var pingTimer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?
    private var reconnectWork: DispatchWorkItem?
    private var connectTimeout: DispatchWorkItem?
    private var captureRestartWork: DispatchWorkItem?
    private var captureRestarts: [CFAbsoluteTime] = []
    private var retryDelay = 0.5
    private var triedLastAddress = false
    private var helloReceived = false
    private var hostDisplayAsleep = false
    private var systemSleeping = false
    private var pathMonitor: NWPathMonitor?
    private var observers: [NSObjectProtocol] = []
    private var pendingLogRequest: ((String?) -> Void)?
    private var tickCount = 0
    private let injector = InputInjector()
    private var searchingSince: CFAbsoluteTime = 0
    private var lastWakeSent: CFAbsoluteTime = 0
    private var viewerStateLogged = false

    private let lastHeard = Locked<CFAbsoluteTime>(0)
    private let pingRtt = Locked<Double>(0)
    private let linkBlocked = Locked(false)

    private let netQueue = DispatchQueue(label: "imaclink.net", qos: .userInteractive)
    private let captureQueue = DispatchQueue(label: "imaclink.capture", qos: .userInteractive)
    private let pipeQueue = DispatchQueue(label: "imaclink.pipe", qos: .userInteractive)

    // --- état « pipeline » (pipeQueue uniquement) ---
    private var pipeVideo: NWConnection?
    private var governor: Governor?
    private var rung = Ladder.all[0]
    private var pipeW = 0, pipeH = 0
    private var blockEncoder: BlockEncoder?
    private var hevc: HEVCEncoder?
    private var encodeGen = 0
    private let differ = TileDiffer()
    private var inFlight = 0
    private var frameId: UInt32 = 0
    private var sendInfo: [UInt32: (CFAbsoluteTime, Int)] = [:]
    private var lastProgress = CFAbsoluteTimeGetCurrent()
    private var lastSendTime: CFAbsoluteTime = 0
    private var latencyMs: Double = 0
    private var viewerMs: Double = 0
    private var lastTiles = 0
    private var keyframes = 0
    private var pumpScheduled = false
    private var rungMemoryKey = ""
    private let meter = RateMeter()
    private let maxInFlight = 2

    // --- capture ↔ pipeline (pendingLock) ---
    private let pendingLock = NSLock()
    private var pending: CMSampleBuffer?
    private var latest: CMSampleBuffer?
    private var capturedCount = 0, droppedCount = 0
    private var dirtyAccum: Double = 0

    override init() {
        super.init()
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.systemWillSleep()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.systemDidWake()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensDidSleep()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensDidWake()
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            self?.screenParametersChanged()
        })
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.networkChanged() }
        }
        monitor.start(queue: netQueue)
        pathMonitor = monitor
    }

    // MARK: Démarrage / arrêt

    func start() {
        guard !running else { return }
        running = true
        retryDelay = 0.5
        triedLastAddress = false
        searchingSince = 0
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical], reason: "iMacLink streaming")
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        statsTimer = t
        log("session : démarrage")
        discover()
        onStateChange?()
    }

    func stop(reason: ByeReason = .stopped) {
        let wasRunning = running
        running = false
        reconnectWork?.cancel(); reconnectWork = nil
        browser?.cancel(); browser = nil
        teardown(restart: false, bye: reason)
        releaseVirtualDisplay(now: true)
        statsTimer?.invalidate(); statsTimer = nil
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        if wasRunning { log("session : arrêt (\(reason))") }
        status("Stopped")
        onStateChange?()
    }

    /// Pour les réglages qui demandent une nouvelle session (recopie, Wi-Fi, nom de l'écran…).
    func restart() {
        stop(reason: .reconfiguring)
        start()
    }

    var lastStatus: String { Lv(statusKey, statusArgs) }
    var rungLabel: String {
        guard let r = currentRung else { return "" }
        return rungAutomatic ? r.displayLabel : r.displayLabel + " " + L("(manual)")
    }

    /// `key` est la phrase anglaise (traduite à l'affichage), `args` ses variables.
    private func status(_ key: String, _ args: String...) {
        let apply = {
            self.statusKey = key
            self.statusArgs = args
            self.onStatus?(self.lastStatus)
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    // MARK: Découverte / connexion

    private func discover() {
        guard running, !systemSleeping, video == nil, browser == nil else { return }
        reconnectWork?.cancel(); reconnectWork = nil

        if let addr = options.manualAddress, !addr.isEmpty {
            status("Connecting to %@…", addr)
            connect(to: endpoint(addr), via: "adresse manuelle")
            return
        }
        // 1) La dernière adresse qui a marché : évite d'attendre Bonjour après une veille.
        if !triedLastAddress, let last = UserDefaults.standard.string(forKey: "lastViewerAddress"), !last.isEmpty {
            triedLastAddress = true
            status("Reconnecting to the iMac…")
            connect(to: endpoint(last), via: "dernière adresse \(last)")
            return
        }
        // 2) Bonjour.
        triedLastAddress = false
        status("Looking for the iMac… (cable plugged in? Viewer running?)")
        let b = NWBrowser(for: .bonjour(type: Link.serviceType, domain: nil),
                          using: Link.tcpParameters(allowWiFi: options.allowWiFi))
        b.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async {
                guard let self = self, self.running, self.video == nil, let r = results.first else { return }
                self.connect(to: r.endpoint, via: "Bonjour")
            }
        }
        b.stateUpdateHandler = { [weak self] state in
            if case .failed(let err) = state {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    log("bonjour : échec \(err)")
                    self.browser?.cancel(); self.browser = nil
                    self.scheduleReconnect()
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private func endpoint(_ address: String) -> NWEndpoint {
        .hostPort(host: NWEndpoint.Host(address), port: NWEndpoint.Port(rawValue: Link.port)!)
    }

    private func connect(to endpoint: NWEndpoint, via: String) {
        browser?.cancel(); browser = nil
        token += 1
        let tok = token
        helloReceived = false
        lastHeard.set(CFAbsoluteTimeGetCurrent())
        log("connexion (\(via)) → \(endpoint)")

        let params = Link.tcpParameters(allowWiFi: options.allowWiFi)
        let v = NWConnection(to: endpoint, using: params)
        let c = NWConnection(to: endpoint, using: params)
        video = v; control = c

        v.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self = self, tok == self.token else { return }
                switch state {
                case .ready:
                    var w = ByteWriter(); w.u32(0)
                    v.sendMessage(.channel, w.data)
                    self.status("Connected, negotiating…")
                    v.readMessages({ [weak self] type, body in
                        self?.handleVideoMessage(type, body, tok: tok)
                    }, onClose: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self = self, tok == self.token else { return }
                            self.connectionLost("canal vidéo fermé par l'iMac")
                        }
                    })
                case .failed(let err):
                    self.connectionLost("connexion vidéo : \(err)")
                default:
                    break
                }
            }
        }
        c.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self = self, tok == self.token else { return }
                switch state {
                case .ready:
                    var w = ByteWriter(); w.u32(1)
                    c.sendMessage(.channel, w.data)
                    c.readMessages({ [weak self] type, body in
                        self?.handleControlMessage(type, body)
                    }, onClose: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self = self, tok == self.token else { return }
                            self.connectionLost("canal de contrôle fermé")
                        }
                    })
                case .failed(let err):
                    self.connectionLost("connexion de contrôle : \(err)")
                default:
                    break
                }
            }
        }
        v.start(queue: netQueue)
        c.start(queue: netQueue)

        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, tok == self.token, !self.helloReceived else { return }
            self.connectionLost("pas de réponse de l'iMac (\(via))")
        }
        connectTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
    }

    private func connectionLost(_ reason: String) {
        guard video != nil || connected else { return }
        log("connexion perdue : \(reason)")
        let was = connected
        teardown(restart: true, bye: nil)
        if was { status("iMac disconnected, reconnecting…") } else { status("iMac unreachable, retrying…") }
    }

    /// netQueue
    private func handleVideoMessage(_ type: MsgType, _ body: Data, tok: Int) {
        lastHeard.set(CFAbsoluteTimeGetCurrent())
        switch type {
        case .ack where body.count >= 4:
            let id = body.u32(at: 0)
            let vms = body.count >= 8 ? Double(body.f32(at: 4)) : 0
            pipeQueue.async { self.handleAck(id, viewerMs: vms) }
        case .keyframeRequest:
            pipeQueue.async {
                log("hevc : l'iMac demande une image clé")
                self.hevc?.requestKeyframe()
                self.refreshFromLatest()
            }
        case .hello where body.count >= 16:
            let version = body.u32(at: 0)
            var info = ViewerInfo()
            info.pxW = Int(body.u32(at: 4))
            info.pxH = Int(body.u32(at: 8))
            info.scale = max(1, CGFloat(body.f32(at: 12)))
            if body.count >= 20 {
                info.caps = ViewerCaps(rawValue: body.u32(at: 16))
                if let nameField = body.string(at: 20) {
                    info.name = nameField.0
                    if let verField = body.string(at: nameField.1) { info.appVersion = verField.0 }
                }
            } else {
                info.caps = [.bc7]
            }
            DispatchQueue.main.async {
                guard tok == self.token else { return }
                self.handleHello(version: version, info: info)
            }
        default:
            break
        }
    }

    /// netQueue
    private func handleControlMessage(_ type: MsgType, _ body: Data) {
        let now = CFAbsoluteTimeGetCurrent()
        lastHeard.set(now)
        switch type {
        case .pong where body.count >= 8:
            let rtt = (now - body.f64(at: 0)) * 1000
            if rtt >= 0 && rtt < 5000 {
                pingRtt.update { $0 = $0 == 0 ? rtt : $0 * 0.95 + rtt * 0.05 }
            }
        case .logData:
            let text = String(decoding: body, as: UTF8.self)
            DispatchQueue.main.async {
                let cb = self.pendingLogRequest
                self.pendingLogRequest = nil
                cb?(text)
            }
        case .viewerState:
            guard let st = JSONWire.decode(ViewerState.self, body) else {
                log("état de l'iMac illisible (\(body.count) octets)")
                return
            }
            DispatchQueue.main.async { self.viewerStateReceived(st) }
        case .input:
            DispatchQueue.main.async {
                guard self.connected, self.options.forwardInput else { return }
                self.injector.handle(body, display: self.targetDisplayID)
            }
        default:
            break
        }
    }

    private func viewerStateReceived(_ st: ViewerState) {
        let first = !viewerStateLogged
        viewerStateLogged = true
        viewerState = st
        // Son coupé ou rétabli sur l'iMac en cours de session : on suit sans reconnexion.
        if connected, st.audioEnabled != viewer.caps.contains(.audio) {
            if st.audioEnabled { viewer.caps.insert(.audio) } else { viewer.caps.remove(.audio) }
            audioSettingsChanged()
        }
        if !st.macAddresses.isEmpty {
            UserDefaults.standard.set(st.macAddresses, forKey: "viewerMACs")
        }
        if first {
            log("état de l'iMac : \(st.model), macOS \(st.osVersion), MAC \(st.macAddresses.joined(separator: " ")), "
                + "luminosité \(st.brightness < 0 ? "?" : String(format: "%.0f %%", st.brightness * 100)), "
                + "énergie \(st.energyRecommended ? "recommandée" : "à régler")")
        }
        onStateChange?()
    }

    // MARK: Réglages de l'iMac depuis le Mac

    /// Envoie un ordre au Viewer (réglage, luminosité, extinction de l'écran…).
    func sendViewerCommand(_ cmd: ViewerCommand) {
        guard connected, let c = control else { return }
        c.sendMessage(.viewerCommand, JSONWire.encode(cmd))
    }

    /// Change un réglage de l'iMac : appliqué tout de suite ici pour que l'interface suive sans attendre.
    /// `cmd` nil = mise à jour locale seulement (curseur de luminosité qu'on n'envoie pas à chaque pixel).
    func setViewerSetting(_ cmd: ViewerCommand?, local: (inout ViewerState) -> Void) {
        if var st = viewerState { local(&st); viewerState = st }
        if let c = cmd { sendViewerCommand(c) }
        onStateChange?()
    }

    /// Le clavier et la souris de l'iMac pilotent le Mac (ou plus).
    func setForwardInput(_ on: Bool) {
        options.forwardInput = on
        options.save()
        if !on { injector.releaseAll() }
        sendViewerCommand(ViewerCommand("forwardInput", bool: on))
        onStateChange?()
    }

    // MARK: Réveil de l'iMac par le réseau

    var knownMACs: [String] {
        if let m = viewerState?.macAddresses, !m.isEmpty { return m }
        return UserDefaults.standard.stringArray(forKey: "viewerMACs") ?? []
    }

    /// Envoie le paquet magique. Renvoie false si l'adresse MAC de l'iMac n'est pas encore connue.
    @discardableResult
    func wakeIMac() -> Bool {
        let macs = knownMACs
        guard !macs.isEmpty else { return false }
        lastWakeSent = CFAbsoluteTimeGetCurrent()
        // networksetup + sockets : hors du fil principal.
        DispatchQueue.global(qos: .userInitiated).async { WakeOnLAN.send(to: macs) }
        return true
    }

    private func handleHello(version: UInt32, info: ViewerInfo) {
        connectTimeout?.cancel(); connectTimeout = nil
        guard version >= Link.protocolVersion else {
            log("viewer trop ancien : protocole \(version), il faut le \(Link.protocolVersion)")
            teardown(restart: false, bye: nil)
            status("The iMac's Viewer is too old: deploy the new one (bash build.sh viewer --deploy …)")
            scheduleReconnect(after: 15)
            return
        }
        helloReceived = true
        triedLastAddress = false
        retryDelay = 0.5
        viewer = info
        link = LinkInfo.from(path: video?.currentPath)
        if let remote = video?.currentPath?.remoteEndpoint, case .hostPort(let host, _) = remote {
            UserDefaults.standard.set(host.debugDescription, forKey: "lastViewerAddress")
        }
        log("hello : \(info.name) (Viewer \(info.appVersion)), \(info.pxW)×\(info.pxH) @\(info.scale)x, capacités \(info.caps.rawValue), lien \(link.label)")
        beginStreaming()
    }

    // MARK: Session

    private var pinnedRung: Rung? {
        guard options.quality != "auto", let r = Ladder.rung(forKey: options.quality) else { return nil }
        switch r.codec {
        case .bc7: return viewer.caps.contains(.bc7) ? r : nil
        case .bc1: return viewer.caps.contains(.bc1) ? r : nil
        case .hevc: return viewer.caps.contains(.hevc) ? r : nil
        }
    }

    private func beginStreaming() {
        guard let v = video, let c = control else { return }
        let tok = token
        let pxW = viewer.pxW, pxH = viewer.pxH, scale = viewer.scale

        if options.mirror {
            releaseVirtualDisplay(now: true)
            targetDisplayID = CGMainDisplayID()
        } else {
            displayReleaseWork?.cancel(); displayReleaseWork = nil
            if let vd = virtualDisplay, virtualW == pxW, virtualH == pxH {
                log("écran virtuel conservé (reconnexion)")
                targetDisplayID = CGDirectDisplayID(vd.displayID)
            } else {
                virtualDisplay = nil
                guard let vd = makeVirtualDisplay(pxW: pxW, pxH: pxH, scale: scale) else {
                    status("Could not create the virtual display")
                    teardown(restart: false, bye: nil)
                    return
                }
                virtualDisplay = vd
                virtualW = pxW; virtualH = pxH
                let id = CGDirectDisplayID(vd.displayID)
                targetDisplayID = id
                log("écran virtuel créé : « \(options.displayName) » id \(id)")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.selectMode(displayID: id, pxW: pxW, scale: scale)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.arrangeVirtualDisplay() }
            }
        }
        capW = pxW; capH = pxH

        let memoryKey = "rung.\(link.kind.rawValue).\(link.baudrate)"
        let remembered = UserDefaults.standard.string(forKey: memoryKey).flatMap { Ladder.rung(forKey: $0) }
        let gov = Governor(caps: viewer.caps, link: link, pinned: pinnedRung, remembered: remembered)
        let lz4 = options.lz4
        pipeQueue.async {
            self.rungMemoryKey = memoryKey
            if self.blockEncoder == nil {
                do { self.blockEncoder = try BlockEncoder() } catch {
                    self.status("Metal error: %@", error.localizedDescription)
                }
            }
            self.pipeVideo = v
            self.pipeW = pxW; self.pipeH = pxH
            self.governor = gov
            self.inFlight = 0
            self.sendInfo.removeAll()
            self.differ.useLZ4 = lz4
            self.applyRung(gov.current, reason: gov.lastDecision)
        }

        if options.localCursor {
            let tracker = CursorTracker(displayID: targetDisplayID) { type, data in c.sendMessage(type, data) }
            tracker.start()
            cursor = tracker
        }
        startAudio(c)
        startPing(c)
        if hostDisplayAsleep {
            var w = ByteWriter(); w.u32(1); c.sendMessage(.displaySleep, w.data)
        }
        c.sendMessage(.viewerCommand, JSONWire.encode(ViewerCommand("forwardInput", bool: options.forwardInput)))
        c.sendMessage(.viewerCommand, JSONWire.encode(ViewerCommand("localCursor", bool: options.localCursor)))
        c.sendMessage(.viewerCommand, JSONWire.encode(ViewerCommand("language", string: L10n.shared.code)))

        connected = true
        searchingSince = 0
        viewerStateLogged = false
        lastHeard.set(CFAbsoluteTimeGetCurrent())
        PowerManager.shared.setSessionActive(true)
        startCapture(tok: tok)
        onStateChange?()
    }

    private func teardown(restart: Bool, bye: ByeReason?) {
        token += 1
        let wasConnected = connected
        connected = false
        currentRung = nil
        helloReceived = false
        connectTimeout?.cancel(); connectTimeout = nil
        captureRestartWork?.cancel(); captureRestartWork = nil
        if let s = stream { s.stopCapture { _ in } }
        stream = nil
        cursor?.stop(); cursor = nil
        stopAudio()
        stopPing()
        injector.releaseAll()

        let v = video, c = control
        video = nil; control = nil
        if let b = bye, let c = c, wasConnected {
            var w = ByteWriter(); w.u32(b.rawValue)
            c.sendMessage(.bye, w.data)
            // Laisse partir le message d'au revoir avant de fermer.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { v?.cancel(); c.cancel() }
        } else {
            v?.cancel(); c?.cancel()
        }

        pendingLock.lock(); pending = nil; latest = nil; capturedCount = 0; droppedCount = 0; dirtyAccum = 0
        pendingLock.unlock()
        pipeQueue.async {
            self.pipeVideo = nil
            self.inFlight = 0
            self.sendInfo.removeAll()
            self.hevc?.invalidate(); self.hevc = nil
            self.governor = nil
            self.encodeGen += 1
        }
        if wasConnected {
            PowerManager.shared.setSessionActive(false)
            releaseVirtualDisplay(now: false)
        }
        if let cb = pendingLogRequest { pendingLogRequest = nil; cb(nil) }
        if restart && running { scheduleReconnect() }
        onStateChange?()
    }

    private func scheduleReconnect(after delay: Double? = nil) {
        guard running, !systemSleeping else { return }
        reconnectWork?.cancel()
        let d = delay ?? retryDelay
        retryDelay = min(retryDelay * 2, 5)
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.running, self.video == nil else { return }
            self.discover()
        }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: work)
    }

    // MARK: Veille, réveil, changements d'écran ou de réseau

    private func systemWillSleep() {
        log("système : mise en veille")
        systemSleeping = true
        reconnectWork?.cancel(); reconnectWork = nil
        browser?.cancel(); browser = nil
        if video != nil { teardown(restart: false, bye: .sleeping) }
        status("Mac asleep")
    }

    private func systemDidWake() {
        log("système : réveil")
        systemSleeping = false
        guard running else { return }
        retryDelay = 0.5
        triedLastAddress = false
        searchingSince = 0
        if video == nil {
            browser?.cancel(); browser = nil
            status("Awake: reconnecting to the iMac…")
            scheduleReconnect(after: 0.8)
        }
    }

    private func screensDidSleep() {
        hostDisplayAsleep = true
        log("écrans du Mac en veille")
        guard connected, let c = control else { return }
        var w = ByteWriter(); w.u32(1)
        c.sendMessage(.displaySleep, w.data)
    }

    private func screensDidWake() {
        hostDisplayAsleep = false
        log("écrans du Mac réveillés")
        guard connected, let c = control else { return }
        var w = ByteWriter(); w.u32(0)
        c.sendMessage(.displaySleep, w.data)
        cursor?.resend()
        // ScreenCaptureKit cesse souvent de produire après une veille de l'écran : on reconstruit la capture.
        scheduleCaptureRestart("réveil de l'écran", after: 0.5)
    }

    private func screenParametersChanged() {
        guard connected, CFAbsoluteTimeGetCurrent() - streamStartedAt > 3 else { return }
        if !options.mirror, let vd = virtualDisplay {
            var count: UInt32 = 0
            CGGetActiveDisplayList(0, nil, &count)
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
            CGGetActiveDisplayList(count, &ids, &count)
            if !ids.contains(CGDirectDisplayID(vd.displayID)) {
                connectionLost("l'écran virtuel a disparu")
                return
            }
        }
        scheduleCaptureRestart("configuration des écrans modifiée", after: 1.5)
    }

    private func networkChanged() {
        // Câble branché, interface qui remonte : on relance la recherche tout de suite.
        guard running, !connected, video == nil, !systemSleeping else { return }
        retryDelay = 0.5
        browser?.cancel(); browser = nil
        scheduleReconnect(after: 0.3)
    }

    // MARK: Écran virtuel

    private func makeVirtualDisplay(pxW: Int, pxH: Int, scale: CGFloat) -> CGVirtualDisplay? {
        let desc = CGVirtualDisplayDescriptor()
        if desc.responds(to: NSSelectorFromString("setDispatchQueue:")) {
            desc.setDispatchQueue(DispatchQueue.main)
        } else {
            desc.queue = DispatchQueue.main
        }
        desc.name = options.displayName.isEmpty ? "iMac" : options.displayName
        desc.maxPixelsWide = UInt32(pxW)
        desc.maxPixelsHigh = UInt32(pxH)
        let mmW = 597.0 // 27"
        desc.sizeInMillimeters = CGSize(width: mmW, height: mmW * Double(pxH) / Double(pxW))
        desc.vendorID = 0x1A4C
        desc.productID = 0x0527
        desc.serialNum = 0x0001

        guard let display = CGVirtualDisplay(descriptor: desc) as CGVirtualDisplay? else { return nil }
        let ptW = Int((CGFloat(pxW) / scale).rounded()), ptH = Int((CGFloat(pxH) / scale).rounded())
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = scale > 1 ? 1 : 0
        var modes: [CGVirtualDisplayMode] = [
            CGVirtualDisplayMode(width: UInt32(ptW), height: UInt32(ptH), refreshRate: 60)
        ]
        if ptW != pxW {
            modes.append(CGVirtualDisplayMode(width: UInt32(pxW), height: UInt32(pxH), refreshRate: 60))
        }
        settings.modes = modes
        guard display.apply(settings) else { return nil }
        return display
    }

    /// Choisit le mode HiDPI dont la définition native = celle de l'iMac (ex. 2560×1440 pt @2x = 5120×2880 px).
    private func selectMode(displayID: CGDirectDisplayID, pxW: Int, scale: CGFloat) {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] else { return }
        let wantPt = Int((CGFloat(pxW) / scale).rounded())
        if let cur = CGDisplayCopyDisplayMode(displayID), cur.pixelWidth == pxW, cur.width == wantPt { return }
        let pick = modes.first(where: { $0.pixelWidth == pxW && $0.width == wantPt })
            ?? modes.first(where: { $0.pixelWidth == pxW })
        if let m = pick { CGDisplaySetDisplayMode(displayID, m, nil) }
    }

    /// Place l'écran de l'iMac à gauche, à droite, au-dessus ou en dessous de l'écran principal.
    func arrangeVirtualDisplay() {
        guard !options.mirror, let vd = virtualDisplay, options.position != .manual else { return }
        let id = CGDirectDisplayID(vd.displayID)
        let main = CGMainDisplayID()
        guard main != id else { return } // capot fermé : l'iMac est l'écran principal, rien à placer
        let mb = CGDisplayBounds(main), vb = CGDisplayBounds(id)
        var x = 0.0, y = 0.0
        switch options.position {
        case .left: x = mb.minX - vb.width; y = mb.midY - vb.height / 2
        case .right: x = mb.maxX; y = mb.midY - vb.height / 2
        case .above: x = mb.midX - vb.width / 2; y = mb.minY - vb.height
        case .below: x = mb.midX - vb.width / 2; y = mb.maxY
        case .manual: return
        }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let config = cfg else { return }
        CGConfigureDisplayOrigin(config, id, Int32(x.rounded()), Int32(y.rounded()))
        let r = CGCompleteDisplayConfiguration(config, .permanently)
        log("disposition : \(options.position.label) → (\(Int(x)), \(Int(y))) \(r == .success ? "ok" : "erreur \(r.rawValue)")")
    }

    private func releaseVirtualDisplay(now: Bool) {
        displayReleaseWork?.cancel(); displayReleaseWork = nil
        guard virtualDisplay != nil else { return }
        if now {
            virtualDisplay = nil
            virtualW = 0; virtualH = 0
            log("écran virtuel retiré")
            return
        }
        // Coupure brève (veille, câble) : on garde l'écran 30 s pour que les fenêtres ne sautent pas.
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.connected else { return }
            log("écran virtuel retiré (iMac absent depuis 30 s)")
            self.virtualDisplay = nil
            self.virtualW = 0; self.virtualH = 0
        }
        displayReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    // MARK: Capture

    private func startCapture(tok: Int) {
        let displayID = targetDisplayID
        let width = capW, height = capH
        let showsCursor = !options.localCursor
        streamStartedAt = CFAbsoluteTimeGetCurrent()
        Task { [weak self] in
            guard let self = self else { return }
            do {
                var found: SCDisplay?
                for _ in 0..<40 { // l'écran virtuel met un instant à apparaître
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    found = content.displays.first(where: { $0.displayID == displayID })
                    if found != nil { break }
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
                guard let display = found else {
                    await MainActor.run {
                        guard tok == self.token else { return }
                        self.connectionLost("écran introuvable pour la capture")
                    }
                    return
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let cfg = SCStreamConfiguration()
                cfg.width = width
                cfg.height = height
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                cfg.queueDepth = 6
                cfg.showsCursor = showsCursor
                cfg.colorSpaceName = CGColorSpace.sRGB
                let s = SCStream(filter: filter, configuration: cfg, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.captureQueue)
                try await s.startCapture()
                await MainActor.run {
                    if tok == self.token && self.connected {
                        self.stream = s
                        self.streamStartedAt = CFAbsoluteTimeGetCurrent()
                        if self.options.mirror {
                            self.status("Mirroring to %@", self.viewer.name)
                        } else {
                            self.status("Extended display on %@", self.viewer.name)
                        }
                    } else {
                        s.stopCapture { _ in }
                    }
                }
            } catch {
                await MainActor.run {
                    guard tok == self.token else { return }
                    log("capture : \(error.localizedDescription)")
                    self.status("Screen capture failed: %@", error.localizedDescription)
                    self.scheduleCaptureRestart("échec de la capture", after: 2)
                }
            }
        }
    }

    private func scheduleCaptureRestart(_ reason: String, after delay: Double) {
        guard connected else { return }
        captureRestartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restartCapture(reason) }
        captureRestartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func restartCapture(_ reason: String) {
        captureRestartWork = nil
        guard connected else { return }
        let now = CFAbsoluteTimeGetCurrent()
        captureRestarts = captureRestarts.filter { now - $0 < 30 } + [now]
        if captureRestarts.count > 6 {
            captureRestarts.removeAll()
            connectionLost("capture instable")
            return
        }
        log("capture : redémarrage (\(reason))")
        if let s = stream { s.stopCapture { _ in } }
        stream = nil
        pipeQueue.async {
            self.differ.reset()
            self.hevc?.requestKeyframe()
        }
        startCapture(tok: token)
        cursor?.resend()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int,
              let frameStatus = SCFrameStatus(rawValue: rawStatus),
              frameStatus == .complete else { return }

        // Surface modifiée (sert au réglage automatique pour estimer le débit nécessaire).
        var dirtyPixels = 0.0
        if let pb = sampleBuffer.imageBuffer {
            let total = Double(CVPixelBufferGetWidth(pb) * CVPixelBufferGetHeight(pb))
            var area = 0.0
            if let rects = info[.dirtyRects] as? [NSDictionary] {
                for d in rects {
                    if let r = CGRect(dictionaryRepresentation: d as CFDictionary) { area += Double(r.width * r.height) }
                }
            } else {
                area = total
            }
            dirtyPixels = min(area, total)
        }

        let blocked = linkBlocked.get()
        pendingLock.lock()
        if pending != nil && blocked { droppedCount += 1 }
        capturedCount += 1
        dirtyAccum += dirtyPixels
        pending = sampleBuffer
        latest = sampleBuffer
        pendingLock.unlock()
        pipeQueue.async { self.pump() }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard stream === self.stream else { return }
            log("capture arrêtée : \(error.localizedDescription)")
            self.stream = nil
            self.scheduleCaptureRestart("capture arrêtée par macOS", after: 0.5)
        }
    }

    // MARK: Pipeline (pipeQueue)

    private func applyRung(_ r: Rung, reason: String) {
        rung = r
        governor?.noteRungChange()
        encodeGen += 1
        inFlight = 0
        let w = pipeW, h = pipeH
        if r.codec == .hevc {
            let bitrate = governor?.hevcBitrate ?? 40_000_000
            if let enc = hevc, enc.width == w, enc.height == h {
                enc.setBitrate(bitrate)
            } else {
                hevc?.invalidate()
                hevc = HEVCEncoder(width: w, height: h, bitrate: bitrate)
            }
            if hevc == nil, let fallback = governor?.rungs.last(where: { $0.codec != .hevc }) {
                log("qualité : HEVC indisponible, repli sur \(fallback.label)")
                governor?.reset(to: fallback)
                applyRung(fallback, reason: "HEVC indisponible")
                return
            }
            hevc?.requestKeyframe()
        } else {
            hevc?.invalidate(); hevc = nil
            differ.reset()
        }
        let texW = r.codec.isBlock ? Link.roundUp(w, Link.tilePixels) : w
        let texH = r.codec.isBlock ? Link.roundUp(h, Link.tilePixels) : h
        var m = ByteWriter()
        m.u32(r.codec.rawValue)
        m.u32(UInt32(w)); m.u32(UInt32(h)); m.u32(UInt32(texW)); m.u32(UInt32(texH))
        pipeVideo?.sendMessage(.config, m.data)
        log("qualité : \(r.label) — \(reason)")
        let automatic = governor?.isAutomatic ?? true
        DispatchQueue.main.async {
            self.currentRung = r
            self.rungAutomatic = automatic
            self.lastDecision = reason
            self.onStateChange?()
        }
        refreshFromLatest()
    }

    /// Renvoie la dernière image capturée (changement de qualité, image clé demandée, écran immobile).
    private func refreshFromLatest() {
        pendingLock.lock()
        if pending == nil { pending = latest }
        pendingLock.unlock()
        pump()
    }

    /// Encode la dernière image disponible si le lien suit.
    private func pump() {
        guard let conn = pipeVideo else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if inFlight >= maxInFlight {
            if now - lastProgress > 1.0 {
                log("flux : accusé de réception perdu, reprise")
                inFlight = 0
            } else {
                linkBlocked.set(true)
                return
            }
        }
        // Cadence du palier (30 ou 60 i/s).
        let minGap = 1.0 / Double(rung.fps) - 0.002
        let wait = minGap - (now - lastSendTime)
        if wait > 0 {
            if !pumpScheduled {
                pumpScheduled = true
                pipeQueue.asyncAfter(deadline: .now() + wait) {
                    self.pumpScheduled = false
                    self.pump()
                }
            }
            return
        }

        pendingLock.lock(); let sb = pending; pending = nil; pendingLock.unlock()
        guard let sample = sb, let pb = sample.imageBuffer else { return }
        linkBlocked.set(false)
        lastSendTime = now

        if rung.codec == .hevc {
            guard let enc = hevc else { return }
            frameId &+= 1
            let id = frameId, gen = encodeGen, submit = now
            inFlight += 1
            lastProgress = now
            enc.encode(pb, pts: sample.presentationTimeStamp) { [weak self] packet in
                guard let self = self else { return }
                self.pipeQueue.async {
                    guard gen == self.encodeGen, let out = self.pipeVideo else { return }
                    guard let p = packet else {
                        self.inFlight = max(0, self.inFlight - 1)
                        return
                    }
                    var w = ByteWriter(capacity: p.data.count + 64)
                    w.u32(id)
                    w.u32(p.keyframe ? 1 : 0)
                    w.u32(UInt32(p.parameterSets.count))
                    for s in p.parameterSets { w.u32(UInt32(s.count)); w.bytes(s) }
                    w.u32(UInt32(p.data.count))
                    w.bytes(p.data)
                    self.sendInfo[id] = (submit, w.data.count)
                    if p.keyframe { self.keyframes += 1 }
                    self.meter.add(bytes: w.data.count)
                    self.governor?.noteSent(bytes: w.data.count, rawBytes: 0)
                    out.sendMessage(.hevcFrame, w.data)
                }
            }
        } else {
            guard let enc = blockEncoder, let blocks = enc.encode(pb, codec: rung.codec) else { return }
            frameId &+= 1
            guard let payload = differ.makeFramePayload(blocks: blocks, encoder: enc, frameId: frameId) else {
                return // rien n'a changé
            }
            inFlight += 1
            lastProgress = now
            lastTiles = payload.tiles
            sendInfo[frameId] = (now, payload.data.count)
            meter.add(bytes: payload.data.count)
            governor?.noteSent(bytes: payload.data.count, rawBytes: payload.rawBytes)
            conn.sendMessage(.frame, payload.data)
        }
    }

    private func handleAck(_ id: UInt32, viewerMs: Double) {
        inFlight = max(0, inFlight - 1)
        lastProgress = CFAbsoluteTimeGetCurrent()
        if let info = sendInfo.removeValue(forKey: id) {
            let ms = (lastProgress - info.0) * 1000
            latencyMs = latencyMs == 0 ? ms : latencyMs * 0.85 + ms * 0.15
            self.viewerMs = viewerMs
            governor?.noteAck(ms: ms, bytes: info.1, viewerMs: viewerMs)
        }
        if sendInfo.count > 240 { sendInfo.removeAll() }
        pump()
    }

    /// Toutes les secondes : bilan pour le réglage automatique.
    private func governorTick() {
        pendingLock.lock()
        let frames = capturedCount, dropped = droppedCount, dirty = dirtyAccum
        capturedCount = 0; droppedCount = 0; dirtyAccum = 0
        pendingLock.unlock()
        guard let gov = governor else { return }
        gov.noteCapture(frames: frames, dropped: dropped, dirtyPixels: dirty)
        if let settled = gov.settledRung, !rungMemoryKey.isEmpty,
           UserDefaults.standard.string(forKey: rungMemoryKey) != settled.key {
            UserDefaults.standard.set(settled.key, forKey: rungMemoryKey)
            log("qualité : \(settled.label) mémorisé pour ce lien")
        }
        let next = gov.tick()
        if !gov.note.isEmpty { log("qualité : " + gov.note); gov.note = "" }
        if let next = next {
            applyRung(next, reason: gov.lastDecision)
        } else if rung.codec == .hevc, let enc = hevc, abs(enc.bitrate - gov.hevcBitrate) > 5_000_000 {
            enc.setBitrate(gov.hevcBitrate)
        }
    }

    /// Qualité choisie dans le menu (« auto » ou palier forcé).
    func setQuality(_ key: String) {
        options.quality = key
        options.save()
        let pin = pinnedRung
        pipeQueue.async {
            guard let gov = self.governor else { return }
            gov.pinned = pin
            if pin == nil { gov.reset(to: self.rung) }
            let target = gov.current
            if target != self.rung {
                self.applyRung(target, reason: pin == nil ? "retour en automatique" : "choisi dans le menu")
            } else {
                let automatic = pin == nil
                DispatchQueue.main.async {
                    self.currentRung = target
                    self.rungAutomatic = automatic
                    self.onStateChange?()
                }
            }
        }
    }

    // MARK: Son

    private func startAudio(_ c: NWConnection) {
        guard options.audio, viewer.caps.contains(.audio) else { return }
        guard #available(macOS 14.2, *) else {
            log("son : il faut macOS 14.2 ou plus récent sur le Mac")
            return
        }
        let tap = SystemAudioTap()
        tap.onFormat = { rate, channels in
            var w = ByteWriter(); w.f64(rate); w.u32(UInt32(channels))
            c.sendMessage(.audioFormat, w.data)
        }
        tap.onPCM = { data, frames in
            var w = ByteWriter(capacity: data.count + 4)
            w.u32(UInt32(frames)); w.bytes(data)
            c.sendMessage(.audioData, w.data)
        }
        do {
            try tap.start(muteLocal: options.muteMacSpeakers)
            audioTap = tap
        } catch {
            log("son : \(error)")
            status("Sound unavailable: %@", "\(error)")
        }
        volumeWatcher.onChange = { v, muted in
            var w = ByteWriter(); w.f32(v); w.u32(muted ? 1 : 0)
            c.sendMessage(.volume, w.data)
        }
        volumeWatcher.start()
    }

    private func stopAudio() {
        volumeWatcher.stop()
        if #available(macOS 14.2, *) {
            (audioTap as? SystemAudioTap)?.stop()
        }
        audioTap = nil
    }

    /// Couper/rétablir le son en cours de session.
    func audioSettingsChanged() {
        guard connected, let c = control else { return }
        stopAudio()
        startAudio(c)
    }

    // MARK: Ping (60 Hz) et surveillance

    private func startPing(_ c: NWConnection) {
        stopPing()
        let t = DispatchSource.makeTimerSource(queue: netQueue)
        t.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        t.setEventHandler {
            var w = ByteWriter(capacity: 8)
            w.f64(CFAbsoluteTimeGetCurrent())
            c.sendMessage(.ping, w.data)
        }
        t.resume()
        pingTimer = t
    }

    private func stopPing() {
        pingTimer?.cancel()
        pingTimer = nil
    }

    private func tick() {
        tickCount += 1
        let now = CFAbsoluteTimeGetCurrent()
        // Connexion à moitié ouverte (veille, câble débranché) : plus rien ne revient de l'iMac.
        if connected && now - lastHeard.get() > 4.5 {
            connectionLost("plus de réponse de l'iMac depuis 4 s")
            return
        }
        // iMac introuvable depuis 5 s : peut-être en veille, on le réveille (au plus toutes les 30 s).
        if !connected {
            if searchingSince == 0 { searchingSince = now }
            if options.wakeIMac, !systemSleeping, now - searchingSince > 5, now - lastWakeSent > 30, !knownMACs.isEmpty {
                wakeIMac()
            }
        }
        let (fps, mbps) = meter.sample()
        let ping = pingRtt.get()
        let logNow = tickCount % 10 == 0
        pipeQueue.async {
            self.governorTick()
            self.pump() // relance si bloqué
            let lat = self.latencyMs, label = self.rung.label, vms = self.viewerMs, tiles = self.lastTiles
            let cap = self.governor?.capacity ?? 0
            DispatchQueue.main.async {
                guard self.connected else { return }
                self.stats = HostStats(fps: fps, mbps: mbps, latencyMs: lat, pingMs: ping, capacity: cap)
                let line = String(format: "%@ · %.0f img/s · %.0f Mbit/s · latence %.0f ms · ping %.1f ms",
                                  label, fps, mbps, lat, ping)
                self.onStats?(line)
                if logNow {
                    log(String(format: "stats : %@ · %.1f img/s · %.1f Mbit/s · latence %.1f ms · iMac %.1f ms · ping %.2f ms · %d tuiles · capacité %@",
                               label, fps, mbps, lat, vms, ping, tiles, LinkInfo.format(cap)))
                }
            }
        }
    }

    // MARK: Captures du panneau (--snapshots)

    /// État fictif d'un iMac 5K connecté en Ethernet, pour photographier le panneau. Jamais en usage normal :
    /// la session n'est pas démarrée et rien n'est envoyé.
    func loadDemoState() {
        // Plus aucune réaction aux écrans, au réseau ni à la veille : rien ne doit toucher à l'état fictif.
        for o in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
            NotificationCenter.default.removeObserver(o)
        }
        observers.removeAll()
        pathMonitor?.cancel()
        pathMonitor = nil
        running = true
        connected = true
        viewer = ViewerInfo(name: "iMac 5K 2015", appVersion: Link.appVersion,
                            caps: [.bc7, .bc1, .hevc, .audio, .displaySleep, .remoteSettings, .input],
                            pxW: 5120, pxH: 2880, scale: 2)
        link = LinkInfo(kind: .ethernet, interface: "en8", baudrate: 1_000_000_000, capacityGuess: 900e6)
        currentRung = Rung(codec: .bc7, fps: 60)
        rungAutomatic = true
        stats = HostStats(fps: 60, mbps: 182, latencyMs: 19, pingMs: 0.8, capacity: 900e6)
        var st = ViewerState()
        st.brightness = 0.72
        st.energySleepMinutes = 0
        st.wakeOnNetwork = true
        st.autoRestart = false
        st.macAddresses = ["0c:4d:e9:00:00:01"]
        st.model = "iMac17,1"
        st.osVersion = "12.7.6"
        viewerState = st
        statusKey = "Extended display on %@"
        statusArgs = [viewer.name]
    }

    // MARK: Diagnostics

    func requestViewerLog(_ completion: @escaping (String?) -> Void) {
        guard connected, let c = control else { completion(nil); return }
        pendingLogRequest = completion
        c.sendMessage(.logRequest)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self = self, let cb = self.pendingLogRequest else { return }
            self.pendingLogRequest = nil
            cb(nil)
        }
    }

    /// Résumé en anglais (fichier pour le débogage, lu par n'importe qui sur GitHub).
    func diagnosticsSummary() -> String {
        let p = PowerManager.shared
        let b = PowerManager.battery()
        let modes = ["never", "while streaming", "always"]
        let positions = ["as in Displays settings", "left", "right", "above", "below"]
        var s = "iMacLink Host \(Link.appVersion) (protocol \(Link.protocolVersion))\n"
        s += "Generated: \(Date())\n"
        s += "Mac: \(machineModel()), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        s += "Language: \(L10n.shared.code)\n"
        s += "Status: \(Lv(statusKey, statusArgs))\n"
        s += "Connected: \(connected ? "yes" : "no")\n"
        s += "Viewer: \(viewer.name), Viewer \(viewer.appVersion), \(viewer.pxW)×\(viewer.pxH) @\(viewer.scale)x, caps \(viewer.caps.rawValue)\n"
        s += "Link: \(link.label)\n"
        s += "Quality: \(currentRung?.key ?? "—") (\(rungAutomatic ? "auto" : "manual"), setting \(options.quality)) — \(lastDecision)\n"
        s += "Mode: \(options.mirror ? "mirror" : "extended display \"\(options.displayName)\""), position \(positions[options.position.rawValue])\n"
        s += "Native cursor: \(options.localCursor), LZ4: \(options.lz4), Wi-Fi allowed: \(options.allowWiFi)\n"
        s += "Sound: \(options.audio), Mac speakers muted: \(options.muteMacSpeakers)\n"
        s += "iMac keyboard/mouse: \(options.forwardInput), wake iMac over the network: \(options.wakeIMac) (MAC \(knownMACs.joined(separator: " ")))\n"
        s += "Permissions: screen recording \(Permissions.screenRecording), accessibility \(Permissions.accessibility)\n"
        s += "Energy: prevent sleep \(modes[p.sleepMode.rawValue]), keep display on \(p.keepDisplayOn), closed lid \(p.closedLid) (active: \(p.clamshellOn))\n"
        s += "Battery: \(b.present ? "\(b.percent) %, \(b.onAC ? "on AC" : "on battery")" : "none")\n"
        s += "Last iMac address: \(UserDefaults.standard.string(forKey: "lastViewerAddress") ?? "—")\n"
        if let st = viewerState {
            s += "iMac: \(st.model), macOS \(st.osVersion), keep awake \(st.keepAwake), sleep display with Mac \(st.sleepDisplayWithHost), "
                + "blank after \(st.blankAfterMinutes) min, sound \(st.audioEnabled) (\(st.audioBufferMs) ms), wired only \(st.wiredOnly), "
                + "timeout \(st.timeoutSeconds) s, launch at login \(st.launchAtLogin), brightness \(st.brightness), "
                + "system sleep \(st.energySleepMinutes) min, womp \(st.wakeOnNetwork), autorestart \(st.autoRestart)\n"
        }
        return s
    }

}
