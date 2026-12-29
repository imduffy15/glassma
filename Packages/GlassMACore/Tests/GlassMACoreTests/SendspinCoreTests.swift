import Foundation
import Testing
@testable import GlassMACore

@Suite("ClockSync & SendspinBinaryParser")
struct SendspinCoreTests {
    @Test func clockSyncSelectsLowestRTTAndAppliesOutputDelay() {
        let sync = ClockSync(nowUsProvider: { 10_000_000 })
        #expect(!sync.isSynchronized)

        // Noisy probe (40ms RTT)
        sync.recordProbe(t1: 1_000_000, t2: 6_015_000, t3: 6_016_000, t4: 1_041_000)
        // Clean probe (2ms RTT -> +5_000_000 us offset)
        sync.recordProbe(t1: 2_000_000, t2: 7_001_000, t3: 7_001_000, t4: 2_002_000)

        let becameSynced = sync.finalizeBurst()
        #expect(becameSynced)
        #expect(sync.isSynchronized)
        #expect(sync.offsetUs == 5_000_000)
        #expect(abs(sync.lastRttMs - 2.0) < 0.05)

        // Bluetooth A2DP latency compensation (180ms)
        sync.outputDelayUs = 180_000
        #expect(sync.serverToClientPlayTimeUs(10_000_000) == 4_820_000)
        #expect(sync.clientToServerTimeUs(5_000_000) == 10_000_000)
    }

    @Test func clockSyncSmoothsDriftAndSnapsJumps() {
        let sync = ClockSync()
        sync.recordProbe(t1: 1_000_000, t2: 2_001_000, t3: 2_001_000, t4: 1_002_000)
        sync.finalizeBurst()
        #expect(sync.offsetUs == 1_000_000)

        // +40ms drift -> damped by 1/4 = +10ms
        sync.recordProbe(t1: 2_000_000, t2: 3_041_000, t3: 3_041_000, t4: 2_002_000)
        #expect(!sync.finalizeBurst())
        #expect(sync.offsetUs == 1_010_000)

        // +500ms jump -> snaps directly
        sync.recordProbe(t1: 3_000_000, t2: 4_511_000, t3: 4_511_000, t4: 3_002_000)
        sync.finalizeBurst()
        #expect(sync.offsetUs == 1_510_000)
    }

    @Test func parsesV1AndV2BinaryAudioFrames() {
        let pcm = Data([0x00, 0x40, 0x00, 0xC0]) // +0.5 left, -0.5 right (16-bit LE)

        var v1Packet = Data([4])
        var ts = Int64(987_654_321).bigEndian
        v1Packet.append(Data(bytes: &ts, count: 8))
        v1Packet.append(pcm)

        let v1 = SendspinBinaryParser.parseAudioFrame(v1Packet, mode: .v1Legacy)
        #expect(v1?.serverTimestampUs == 987_654_321)
        #expect(v1?.sendAheadUs == 0)
        #expect(v1?.audioBytes == pcm)

        var v2Packet = Data([4])
        var ts2 = Int64(123_456_789).bigEndian
        var sendAhead = UInt32(250_000).bigEndian
        v2Packet.append(Data(bytes: &ts2, count: 8))
        v2Packet.append(Data(bytes: &sendAhead, count: 4))
        v2Packet.append(pcm)

        let v2 = SendspinBinaryParser.parseAudioFrame(v2Packet, mode: .v2SendAhead)
        #expect(v2?.serverTimestampUs == 123_456_789)
        #expect(v2?.sendAheadUs == 250_000)
        #expect(v2?.audioBytes == pcm)

        let decoded = SendspinBinaryParser.decodePCMToFloatChannels(pcm, channels: 2, bitDepth: 16)
        #expect(decoded.count == 2)
        #expect(abs(decoded[0][0] - 0.5) < 0.001)
        #expect(abs(decoded[1][0] - (-0.5)) < 0.001)

        // Reject non-audio message types and truncated frames
        #expect(SendspinBinaryParser.parseAudioFrame(Data([8, 0, 0, 0, 0, 0, 0, 0, 0, 1]), mode: .v1Legacy) == nil)
        #expect(SendspinBinaryParser.parseAudioFrame(Data([4, 0, 0]), mode: .v1Legacy) == nil)
    }
}
