// Encodeur HEVC matériel (VideoToolbox) réglé pour la faible latence.
// Sert de dernier palier quand le lien est trop lent pour BC7/BC1 (Wi-Fi, vidéo plein écran).

import Foundation
import VideoToolbox
import CoreMedia

struct HEVCPacket {
    let keyframe: Bool
    let parameterSets: [Data]   // VPS, SPS, PPS (seulement sur les images clés)
    let data: Data              // NAL préfixées par leur longueur sur 4 octets
    let encodeMs: Double
}

final class HEVCEncoder {
    private var session: VTCompressionSession?
    private(set) var width = 0, height = 0
    private(set) var bitrate = 0
    private let forceKey = Locked(true)

    init?(width: Int, height: Int, bitrate: Int) {
        self.width = width
        self.height = height
        self.bitrate = bitrate

        var s: VTCompressionSession?
        // Contrôle de débit « faible latence » si l'encodeur le propose, sinon réglage classique.
        let lowLatency = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        var err = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                             codecType: kCMVideoCodecType_HEVC,
                                             encoderSpecification: lowLatency, imageBufferAttributes: nil,
                                             compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                             compressionSessionOut: &s)
        if err != noErr || s == nil {
            log("HEVC : pas de mode faible latence (\(err)), mode classique")
            s = nil
            err = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                             codecType: kCMVideoCodecType_HEVC,
                                             encoderSpecification: nil, imageBufferAttributes: nil,
                                             compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                             compressionSessionOut: &s)
        }
        guard err == noErr, let session = s else {
            log("HEVC : création de l'encodeur impossible (\(err))")
            return nil
        }
        self.session = session

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: 60))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: 1200))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue)
        setBitrate(bitrate)
        VTCompressionSessionPrepareToEncodeFrames(session)
        log("HEVC : encodeur \(width)×\(height) à \(bitrate / 1_000_000) Mbit/s")
    }

    deinit { invalidate() }

    func setBitrate(_ bps: Int) {
        guard let s = session else { return }
        bitrate = bps
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bps))
        // Plafond : 1,5× le débit moyen sur une seconde (évite les rafales qui saturent le lien).
        let limits = [NSNumber(value: bps * 3 / 2 / 8), NSNumber(value: 1)] as CFArray
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: limits)
    }

    func requestKeyframe() { forceKey.set(true) }

    /// Encode une image. `completion` est appelé sur un thread de VideoToolbox (nil si l'image est perdue).
    func encode(_ pixelBuffer: CVPixelBuffer, pts: CMTime, completion: @escaping (HEVCPacket?) -> Void) {
        guard let s = session else { completion(nil); return }
        var key = false
        forceKey.update { k in key = k; k = false }
        let props: CFDictionary? = key ? ([kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary) : nil
        let t0 = CFAbsoluteTimeGetCurrent()
        let err = VTCompressionSessionEncodeFrame(s, imageBuffer: pixelBuffer, presentationTimeStamp: pts,
                                                  duration: .invalid, frameProperties: props,
                                                  infoFlagsOut: nil) { status, _, sample in
            guard status == noErr, let sample = sample else { completion(nil); return }
            completion(HEVCEncoder.packet(from: sample, encodeMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000))
        }
        if err != noErr {
            if key { forceKey.set(true) }
            completion(nil)
        }
    }

    func invalidate() {
        if let s = session {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
        }
        session = nil
    }

    private static func packet(from sample: CMSampleBuffer, encodeMs: Double) -> HEVCPacket? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        var notSync = false
        if let atts = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
           let first = atts.first, let v = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            notSync = v
        }
        let keyframe = !notSync

        var sets: [Data] = []
        if keyframe, let fd = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
            for i in 0..<count {
                var ptr: UnsafePointer<UInt8>?
                var size = 0
                let st = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, parameterSetIndex: i,
                                                                            parameterSetPointerOut: &ptr,
                                                                            parameterSetSizeOut: &size,
                                                                            parameterSetCountOut: nil,
                                                                            nalUnitHeaderLengthOut: nil)
                if st == noErr, let p = ptr, size > 0 { sets.append(Data(bytes: p, count: size)) }
            }
        }

        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let st = data.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
        }
        guard st == noErr else { return nil }
        return HEVCPacket(keyframe: keyframe, parameterSets: sets, data: data, encodeMs: encodeMs)
    }
}
