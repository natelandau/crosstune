import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneAudio

struct CaptureChannelsTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = TemporaryDefaults("CaptureChannelsTests")
        body(suite.defaults)
    }

    @Test(arguments: [(nil, .stereo), ("mono", .mono), ("surround", .stereo)] as [(String?, CaptureChannels)])
    func readsTheStoredChoiceOrStereoWhenNoneIsValid(stored: String?, expected: CaptureChannels) {
        withDefaults {
            $0.set(stored, forKey: CaptureChannels.storageKey)
            #expect(CaptureChannels.stored(in: $0) == expected)
        }
    }

    @Test func recordsTwoChannelsOnlyForStereoOnAStereoInput() {
        #expect(CaptureChannels.resolve(.mono, inputChannels: 2) == 1)
        #expect(CaptureChannels.resolve(.stereo, inputChannels: 1) == 1)
        #expect(CaptureChannels.resolve(.stereo, inputChannels: 2) == 2)
        #expect(CaptureChannels.resolve(.stereo, inputChannels: 4) == 2)
    }

    @Test func doublesTheRateForStereo() {
        let mono = Vocabulary.audioQualities.compactMap { Vocabulary.audioBitrates[$0] }
        #expect(mono.map { CaptureChannels.bitrate(mono: $0, channels: 1) } == mono)
        #expect(mono.map { CaptureChannels.bitrate(mono: $0, channels: 2) } == [96_000, 128_000, 256_000, 320_000])
    }
}
