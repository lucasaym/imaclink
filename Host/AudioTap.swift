// Son du Mac → iMac, sans pilote à installer.
//
// Les apps de ce genre installent souvent un pilote audio virtuel. Depuis macOS 14.2, Core Audio permet de « taper »
// le son de toutes les apps (process tap) et de le couper sur les haut-parleurs du Mac pendant
// qu'on le lit : c'est ce qu'on fait ici. Le son part en PCM 16 bits sur le canal de contrôle.
// Le volume du Mac (touches de volume) est relayé à l'iMac.

import Foundation
import CoreAudio
import AudioToolbox

enum AudioTapError: Error, CustomStringConvertible {
    case status(String, OSStatus)
    case unsupported(String)

    var description: String {
        switch self {
        case .status(let step, let st): return "\(step) (error \(st))"
        case .unsupported(let s): return s
        }
    }
}

enum AudioDevices {
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    /// Sortie son choisie par l'utilisateur (haut-parleurs, casque…).
    static func defaultOutputDevice() -> AudioObjectID {
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return dev
    }

    static func uid(of device: AudioObjectID) -> String? {
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = address(kAudioDevicePropertyDeviceUID)
        let st = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &uid)
        guard st == noErr, let u = uid else { return nil }
        return u.takeRetainedValue() as String
    }

    /// Volume (0…1) et sourdine de la sortie par défaut.
    static func volume() -> (Float, Bool) {
        let dev = defaultOutputDevice()
        guard dev != AudioObjectID(kAudioObjectUnknown) else { return (1, false) }

        var vol: Float32 = 1
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &vol) != noErr {
            vol = 1
            var a2 = address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput)
            size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(dev, &a2, 0, nil, &size, &vol) != noErr {
                a2.mElement = 1
                size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(dev, &a2, 0, nil, &size, &vol) != noErr { vol = 1 }
            }
        }

        var mute: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        var m = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        if AudioObjectGetPropertyData(dev, &m, 0, nil, &size, &mute) != noErr { mute = 0 }
        return (max(0, min(1, vol)), mute != 0)
    }
}

/// Relaie le volume du Mac à l'iMac (scrutation toutes les 250 ms).
final class VolumeWatcher {
    var onChange: ((Float, Bool) -> Void)?
    private var timer: Timer?
    private var lastVolume: Float = -1
    private var lastMuted = false

    func start() {
        stop()
        lastVolume = -1
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func poll() {
        let (v, m) = AudioDevices.volume()
        if abs(v - lastVolume) > 0.005 || m != lastMuted {
            lastVolume = v; lastMuted = m
            onChange?(v, m)
        }
    }
}

@available(macOS 14.2, *)
final class SystemAudioTap {
    var onFormat: ((Double, Int) -> Void)?
    var onPCM: ((Data, Int) -> Void)?           // Int16 stéréo entrelacé, nombre de frames

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "imaclink.audio", qos: .userInteractive)
    private var listener: AudioObjectPropertyListenerBlock?
    private var muteLocal = true
    private(set) var running = false
    private(set) var sampleRate: Double = 48000

    func start(muteLocal: Bool) throws {
        stop()
        self.muteLocal = muteLocal

        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.uuid = UUID()
        desc.muteBehavior = muteLocal ? .mutedWhenTapped : .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(desc, &tap)
        guard err == noErr else { throw AudioTapError.status("creating the audio tap", err) }
        tapID = tap

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioDevices.address(kAudioTapPropertyFormat)
        err = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &asbd)
        guard err == noErr else { stop(); throw AudioTapError.status("reading the format", err) }
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        guard isFloat, asbd.mBitsPerChannel == 32 else {
            stop(); throw AudioTapError.unsupported("unsupported audio format (\(asbd.mBitsPerChannel) bits)")
        }
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let nonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        sampleRate = asbd.mSampleRate

        let outputDevice = AudioDevices.defaultOutputDevice()
        guard let outputUID = AudioDevices.uid(of: outputDevice) else {
            stop(); throw AudioTapError.unsupported("no audio output found")
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "iMacLink",
            kAudioAggregateDeviceUIDKey: "com.lucasaymard.imaclink.tap." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard err == noErr else { stop(); throw AudioTapError.status("creating the aggregate device", err) }
        aggregateID = agg

        onFormat?(asbd.mSampleRate, 2)

        var proc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, queue) { [weak self] _, inInputData, _, _, _ in
            self?.handle(inInputData, channels: channels, nonInterleaved: nonInterleaved)
        }
        guard err == noErr, let p = proc else { stop(); throw AudioTapError.status("reading the sound", err) }
        procID = p
        err = AudioDeviceStart(agg, p)
        guard err == noErr else { stop(); throw AudioTapError.status("starting the sound", err) }
        running = true
        watchDefaultOutput()
        log("son : capture \(Int(asbd.mSampleRate)) Hz, \(channels) canaux, sortie \(outputUID), \(muteLocal ? "haut-parleurs du Mac coupés" : "le Mac joue aussi")")
    }

    func stop() {
        if let l = listener {
            var addr = AudioDevices.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, l)
            listener = nil
        }
        if aggregateID != AudioObjectID(kAudioObjectUnknown) {
            if let p = procID {
                AudioDeviceStop(aggregateID, p)
                AudioDeviceDestroyIOProcID(aggregateID, p)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        running = false
    }

    /// Si la sortie son change (casque branché…), on recrée la capture sur la nouvelle sortie.
    private func watchDefaultOutput() {
        var addr = AudioDevices.address(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self, self.running else { return }
            log("son : la sortie par défaut a changé, nouvelle capture")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                try? self.start(muteLocal: self.muteLocal)
            }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
    }

    private func handle(_ abl: UnsafePointer<AudioBufferList>, channels: Int, nonInterleaved: Bool) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
        guard buffers.count > 0, let first = buffers[0].mData else { return }
        let frames = nonInterleaved ? Int(buffers[0].mDataByteSize) / 4
                                    : Int(buffers[0].mDataByteSize) / (4 * channels)
        guard frames > 0 else { return }

        var out = Data(count: frames * 4)
        out.withUnsafeMutableBytes { raw in
            guard let dst = raw.baseAddress?.assumingMemoryBound(to: Int16.self) else { return }
            if nonInterleaved {
                let l = first.assumingMemoryBound(to: Float.self)
                let r = (buffers.count > 1 ? buffers[1].mData : nil)?.assumingMemoryBound(to: Float.self) ?? l
                for i in 0..<frames {
                    dst[2 * i] = SystemAudioTap.int16(l[i])
                    dst[2 * i + 1] = SystemAudioTap.int16(r[i])
                }
            } else {
                let p = first.assumingMemoryBound(to: Float.self)
                for i in 0..<frames {
                    let a = p[i * channels]
                    let b = channels > 1 ? p[i * channels + 1] : a
                    dst[2 * i] = SystemAudioTap.int16(a)
                    dst[2 * i + 1] = SystemAudioTap.int16(b)
                }
            }
        }
        onPCM?(out, frames)
    }

    @inline(__always) private static func int16(_ f: Float) -> Int16 {
        Int16(max(-1, min(1, f)) * 32767)
    }
}
