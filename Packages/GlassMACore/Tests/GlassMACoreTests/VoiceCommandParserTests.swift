import Foundation
import Testing
@testable import GlassMACore

@Suite("VoiceCommandParser")
struct VoiceCommandParserTests {
    @Test func parsesTransportCommands() {
        #expect(VoiceCommandParser.parse("play") == .play)
        #expect(VoiceCommandParser.parse("Resume music.") == .play)
        #expect(VoiceCommandParser.parse("pause!") == .pause)
        #expect(VoiceCommandParser.parse("stop playing") == .stop)
        #expect(VoiceCommandParser.parse("skip track") == .nextTrack)
        #expect(VoiceCommandParser.parse("previous song") == .previousTrack)
    }

    @Test func parsesVolumeAndMute() {
        #expect(VoiceCommandParser.parse("turn it up") == .volumeUp)
        #expect(VoiceCommandParser.parse("quieter") == .volumeDown)
        #expect(VoiceCommandParser.parse("set volume to 65%") == .setVolume(65))
        #expect(VoiceCommandParser.parse("volume 150") == .setVolume(100))
        #expect(VoiceCommandParser.parse("mute") == .mute)
        #expect(VoiceCommandParser.parse("unmute music") == .unmute)
    }

    @Test func parsesShuffleRepeatAndWhatsPlaying() {
        #expect(VoiceCommandParser.parse("turn on shuffle") == .setShuffle(true))
        #expect(VoiceCommandParser.parse("shuffle off") == .setShuffle(false))
        #expect(VoiceCommandParser.parse("repeat one") == .setRepeat("one"))
        #expect(VoiceCommandParser.parse("repeat all") == .setRepeat("all"))
        #expect(VoiceCommandParser.parse("repeat off") == .setRepeat("off"))
        #expect(VoiceCommandParser.parse("what's playing?") == .whatsPlaying)
        #expect(VoiceCommandParser.parse("what song is this") == .whatsPlaying)
    }

    @Test func parsesPlayQueriesWithRoomAndRadio() {
        #expect(VoiceCommandParser.parse("play Daft Punk") == .playQuery(query: "Daft Punk", targetRoom: nil, radioMode: false))
        #expect(VoiceCommandParser.parse("play chill jazz radio") == .playQuery(query: "chill jazz", targetRoom: nil, radioMode: true))
        #expect(VoiceCommandParser.parse("play Miles Davis in the living room") == .playQuery(query: "Miles Davis", targetRoom: "living room", radioMode: false))
        // Non-room "in the ..." titles stay intact
        #expect(VoiceCommandParser.parse("play Dancing in the Dark") == .playQuery(query: "Dancing in the Dark", targetRoom: nil, radioMode: false))
    }

    @Test func parsesTransferAndMultiRoomGrouping() {
        #expect(VoiceCommandParser.parse("transfer music to the kitchen") == .transferTo("kitchen"))
        #expect(VoiceCommandParser.parse("play on my glasses") == .transferTo("glasses"))
        #expect(VoiceCommandParser.parse("group with the living room") == .groupWith("living room"))
        #expect(VoiceCommandParser.parse("ungroup") == .ungroup)
    }
}
