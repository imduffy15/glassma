import Foundation

public enum SendspinBinaryHeaderMode: Int, Equatable, Sendable {
    /// Sendspin v1 (`version: 1`): 1B type + 8B int64 timestampUs = 9 bytes
    case v1Legacy = 9
    /// Sendspin v2 (`server/activate`): 1B type + 8B int64 timestampUs + 4B uint32 sendAhead = 13 bytes
    case v2SendAhead = 13
}

public struct SendspinAudioFrame: Equatable, Sendable {
    public let serverTimestampUs: Int64
    public let sendAheadUs: UInt32
    public let audioBytes: Data

    public init(serverTimestampUs: Int64, sendAheadUs: UInt32, audioBytes: Data) {
        self.serverTimestampUs = serverTimestampUs
        self.sendAheadUs = sendAheadUs
        self.audioBytes = audioBytes
    }
}

public enum SendspinBinaryParser {
    public static let typeAudioChunk: UInt8 = 4

    public static func parseAudioFrame(_ data: Data, mode: SendspinBinaryHeaderMode) -> SendspinAudioFrame? {
        let headerSize = mode.rawValue
        guard data.count > headerSize else { return nil }
        guard data[data.startIndex] == typeAudioChunk else { return nil }

        let base = data.startIndex
        var tsUnsigned: UInt64 = 0
        for i in 0..<8 {
            tsUnsigned = (tsUnsigned << 8) | UInt64(data[base + 1 + i])
        }
        let timestampUs = Int64(bitPattern: tsUnsigned)

        let sendAheadUs: UInt32
        if mode == .v2SendAhead {
            var sa: UInt32 = 0
            for i in 0..<4 {
                sa = (sa << 8) | UInt32(data[base + 9 + i])
            }
            sendAheadUs = sa
        } else {
            sendAheadUs = 0
        }

        let payload = data.subdata(in: (base + headerSize)..<data.endIndex)
        return SendspinAudioFrame(
            serverTimestampUs: timestampUs,
            sendAheadUs: sendAheadUs,
            audioBytes: payload
        )
    }

    /// Converts interleaved little-endian 16-bit, 24-bit, or 32-bit PCM into normalized Float32 samples
    /// (channel-major arrays suitable for `AVAudioPCMBuffer`).
    public static func decodePCMToFloatChannels(
        _ pcmBytes: Data,
        channels: Int,
        bitDepth: Int
    ) -> [[Float]] {
        guard channels > 0, bitDepth == 16 || bitDepth == 24 || bitDepth == 32 else {
            return []
        }
        let bytesPerSample = bitDepth / 8
        let frameStride = bytesPerSample * channels
        let frameCount = pcmBytes.count / frameStride
        guard frameCount > 0 else { return Array(repeating: [], count: channels) }

        var output = Array(repeating: [Float](repeating: 0, count: frameCount), count: channels)
        pcmBytes.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for frame in 0..<frameCount {
                for ch in 0..<channels {
                    let offset = frame * frameStride + ch * bytesPerSample
                    let sample: Float
                    switch bitDepth {
                    case 16:
                        let lo = UInt16(ptr[offset])
                        let hi = UInt16(ptr[offset + 1]) << 8
                        let val = Int16(bitPattern: lo | hi)
                        sample = Float(val) / 32768.0
                    case 24:
                        let b0 = Int32(ptr[offset])
                        let b1 = Int32(ptr[offset + 1]) << 8
                        let b2 = Int32(ptr[offset + 2]) << 16
                        var val = b0 | b1 | b2
                        if (val & 0x0080_0000) != 0 {
                            val |= Int32(bitPattern: 0xFF00_0000)
                        }
                        sample = Float(val) / 8_388_608.0
                    case 32:
                        let b0 = UInt32(ptr[offset])
                        let b1 = UInt32(ptr[offset + 1]) << 8
                        let b2 = UInt32(ptr[offset + 2]) << 16
                        let b3 = UInt32(ptr[offset + 3]) << 24
                        let val = Int32(bitPattern: b0 | b1 | b2 | b3)
                        sample = Float(val) / 2_147_483_648.0
                    default:
                        sample = 0
                    }
                    output[ch][frame] = sample
                }
            }
        }
        return output
    }
}
