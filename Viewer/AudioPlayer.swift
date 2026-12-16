// Lecture du son du Mac sur l'iMac : PCM 16 bits reçu par le câble, tampon circulaire,
// sortie par AVAudioEngine. Le tampon vise ~60 ms (réglable) : assez pour absorber les à-coups
// du réseau, assez court pour rester calé sur l'image.

import Foundation
import AVFoundation
import os

final class AudioPlayer {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var configObserver: NSObjectProtocol?

    private let capacity = 96_000                       // frames (2 s à 48 kHz)
    private let ring: UnsafeMutablePointer<Int16>
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    // Protégés par `lock` :
    private var readPos = 0, writePos = 0, available = 0
    private var primed = false
    private var targetFrames = 2880
    private(set) var underruns = 0

    private(set) var sampleRate: Double = 0
    private var volume: Float = 1
    private var muted = false
    var targetMs = 60 { didSet { updateTarget() } }

    init() {
        ring = UnsafeMutablePointer<Int16>.allocate(capacity: capacity * 2)
        ring.initialize(repeating: 0, count: capacity * 2)
        lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            guard let self = self, self.source != nil else { return }
            log("son : la sortie de l'iMac a changé, redémarrage du moteur audio")
            try? self.engine.start()
        }
    }

    deinit {
        stop()
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        ring.deallocate()
        lock.deallocate()
    }

    var bufferedMs: Double {
        os_unfair_lock_lock(lock); let a = available; os_unfair_lock_unlock(lock)
        return sampleRate > 0 ? Double(a) / sampleRate * 1000 : 0
    }

    private func updateTarget() {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        os_unfair_lock_lock(lock)
        targetFrames = max(256, Int(Double(targetMs) * rate / 1000))
        os_unfair_lock_unlock(lock)
    }

    /// (Re)démarre la sortie au format envoyé par le Mac.
    func configure(sampleRate rate: Double) {
        if rate == sampleRate, source != nil, engine.isRunning { return }
        stop()
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        sampleRate = rate
        updateTarget()
        reset()

        let node = AVAudioSourceNode(format: format) { [unowned self] isSilence, _, frameCount, abl -> OSStatus in
            self.render(isSilence: isSilence, frames: Int(frameCount), abl: abl)
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        source = node
        applyVolume()
        engine.prepare()
        do {
            try engine.start()
            log("son : lecture \(Int(rate)) Hz, tampon \(targetMs) ms")
        } catch {
            log("son : démarrage impossible — \(error.localizedDescription)")
        }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        if let s = source {
            engine.detach(s)
            source = nil
        }
        sampleRate = 0
        reset()
    }

    func setVolume(_ v: Float, muted m: Bool) {
        volume = max(0, min(1, v))
        muted = m
        applyVolume()
    }

    private func applyVolume() {
        engine.mainMixerNode.outputVolume = muted ? 0 : volume
    }

    private func reset() {
        os_unfair_lock_lock(lock)
        readPos = 0; writePos = 0; available = 0; primed = false
        os_unfair_lock_unlock(lock)
    }

    /// Ajoute des échantillons Int16 stéréo entrelacés (depuis le réseau).
    func push(_ data: Data, frames: Int) {
        guard source != nil, frames > 0, data.count >= frames * 4 else { return }
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let src = raw.baseAddress?.assumingMemoryBound(to: Int16.self) else { return }
            os_unfair_lock_lock(lock)
            var n = frames
            var s = src
            if n > capacity { s += (n - capacity) * 2; n = capacity }
            // Plein : on écrase le plus ancien.
            let overflow = available + n - capacity
            if overflow > 0 {
                readPos = (readPos + overflow) % capacity
                available -= overflow
            }
            var remaining = n
            while remaining > 0 {
                let chunk = min(remaining, capacity - writePos)
                memcpy(ring + writePos * 2, s, chunk * 4)
                writePos = (writePos + chunk) % capacity
                s += chunk * 2
                remaining -= chunk
            }
            available += n
            os_unfair_lock_unlock(lock)
        }
    }

    /// Fil audio temps réel.
    private func render(isSilence: UnsafeMutablePointer<ObjCBool>, frames n: Int,
                        abl: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        guard buffers.count >= 2,
              let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
            isSilence.pointee = true
            return noErr
        }
        var copied = 0
        os_unfair_lock_lock(lock)
        if !primed && available >= targetFrames { primed = true }
        if primed {
            // Trop de retard accumulé (le Mac a envoyé plus vite que l'iMac ne joue) : on rattrape.
            if available > targetFrames * 3 {
                let drop = available - targetFrames
                readPos = (readPos + drop) % capacity
                available -= drop
            }
            copied = min(n, available)
            for i in 0..<copied {
                let idx = ((readPos + i) % capacity) * 2
                l[i] = Float(ring[idx]) / 32768
                r[i] = Float(ring[idx + 1]) / 32768
            }
            readPos = (readPos + copied) % capacity
            available -= copied
            if copied < n { primed = false; underruns += 1 }
        }
        os_unfair_lock_unlock(lock)
        if copied < n {
            for i in copied..<n { l[i] = 0; r[i] = 0 }
        }
        if copied == 0 { isSilence.pointee = true }
        return noErr
    }
}
