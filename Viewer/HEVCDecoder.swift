// Décodeur HEVC (VideoToolbox) pour le palier « vidéo » : utilisé quand le lien est trop lent
// pour BC7/BC1. Sur l'iMac 2015, le décodage HEVC 8 bits est matériel (Skylake).

import Foundation
import VideoToolbox
import CoreMedia

final class HEVCDecoder {
    enum Result {
        case frame(CVPixelBuffer)
        case needKeyframe
        case skipped
    }

    private var session: VTDecompressionSession?
    private var format: CMFormatDescription?
    private var paramSets: [Data] = []
    private(set) var lastDecodeMs: Double = 0

    static var hardwareSupported: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) }

    deinit { reset() }

    func reset() {
        if let s = session {
            VTDecompressionSessionWaitForAsynchronousFrames(s)
            VTDecompressionSessionInvalidate(s)
        }
        session = nil
        format = nil
        paramSets = []
    }

    /// Payload d'un message `.hevcFrame`.
    func decode(_ body: Data) -> Result {
        guard body.count >= 12 else { return .skipped }
        let flags = body.u32(at: 4)
        let count = Int(body.u32(at: 8))
        var off = 12
        var sets: [Data] = []
        for _ in 0..<count {
            guard off + 4 <= body.count else { return .skipped }
            let len = Int(body.u32(at: off)); off += 4
            guard len > 0, off + len <= body.count else { return .skipped }
            sets.append(body.subdata(in: (body.startIndex + off)..<(body.startIndex + off + len)))
            off += len
        }
        guard off + 4 <= body.count else { return .skipped }
        let dataLen = Int(body.u32(at: off)); off += 4
        guard dataLen > 0, off + dataLen <= body.count else { return .skipped }

        let keyframe = flags & 1 != 0
        if keyframe, !sets.isEmpty, session == nil || sets != paramSets {
            rebuild(sets)
        }
        guard let s = session, let fd = format else { return .needKeyframe }

        var block: CMBlockBuffer?
        var st = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                    blockLength: dataLen, blockAllocator: kCFAllocatorDefault,
                                                    customBlockSource: nil, offsetToData: 0, dataLength: dataLen,
                                                    flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard st == noErr, let bb = block else { return .skipped }
        let start = off
        st = body.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base + start, blockBuffer: bb,
                                                 offsetIntoDestination: 0, dataLength: dataLen)
        }
        guard st == noErr else { return .skipped }

        var sample: CMSampleBuffer?
        var size = dataLen
        st = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: fd,
                                       sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                       sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard st == noErr, let sb = sample else { return .skipped }

        var output: CVPixelBuffer?
        var decodeStatus: OSStatus = noErr
        let t0 = CFAbsoluteTimeGetCurrent()
        st = VTDecompressionSessionDecodeFrame(s, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            decodeStatus = status
            output = image
        }
        VTDecompressionSessionWaitForAsynchronousFrames(s)
        lastDecodeMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000

        if st != noErr || decodeStatus != noErr {
            log("hevc : erreur de décodage (\(st), \(decodeStatus)), demande d'image clé")
            reset()
            return .needKeyframe
        }
        guard let pb = output else { return .skipped }
        return .frame(pb)
    }

    private func rebuild(_ sets: [Data]) {
        reset()
        let ptrs: [UnsafeMutablePointer<UInt8>] = sets.map { d in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: d.count)
            d.copyBytes(to: p, count: d.count)
            return p
        }
        defer { ptrs.forEach { $0.deallocate() } }
        let constPtrs: [UnsafePointer<UInt8>] = ptrs.map { UnsafePointer($0) }
        let sizes: [Int] = sets.map { $0.count }

        var fd: CMFormatDescription?
        let st = constPtrs.withUnsafeBufferPointer { pp -> OSStatus in
            sizes.withUnsafeBufferPointer { ss -> OSStatus in
                CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: sets.count,
                    parameterSetPointers: pp.baseAddress!, parameterSetSizes: ss.baseAddress!,
                    nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fd)
            }
        }
        guard st == noErr, let desc = fd else {
            log("hevc : paramètres invalides (\(st))")
            return
        }

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var s: VTDecompressionSession?
        let st2 = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: desc,
                                               decoderSpecification: nil, imageBufferAttributes: attrs as CFDictionary,
                                               outputCallback: nil, decompressionSessionOut: &s)
        guard st2 == noErr, let session = s else {
            log("hevc : création du décodeur impossible (\(st2))")
            return
        }
        self.session = session
        format = desc
        paramSets = sets
        let dims = CMVideoFormatDescriptionGetDimensions(desc)
        log("hevc : décodeur prêt \(dims.width)×\(dims.height), matériel \(HEVCDecoder.hardwareSupported ? "oui" : "non")")
    }
}
