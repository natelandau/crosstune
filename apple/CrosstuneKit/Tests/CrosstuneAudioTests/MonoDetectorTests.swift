@preconcurrency import AVFoundation
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneAudio

@Suite(.timeLimit(.minutes(1))) struct MonoDetectorTests {
    private let root = TemporaryRoot()

    private func file() throws -> URL {
        try root.folder().appending(path: "\(UUID().uuidString).m4a")
    }

    @Test func aOneChannelFileIsMono() throws {
        let url = try file()
        try writeTone(to: url, seconds: 1, channels: 1)

        #expect(try MonoDetector.isMono(url: url))
    }

    struct TwoChannelCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var amplitude: Float = 0.5
        var rightAmplitude: Float = 0.5
        var rightFrequency = 440.0
        let isMono: Bool
    }

    @Test(arguments: [
        TwoChannelCase(testDescription: "the same tone on both channels is mono", isMono: true),
        TwoChannelCase(testDescription: "a tone with a silent right is mono", rightAmplitude: 0, isMono: true),
        TwoChannelCase(testDescription: "a different tone on each is stereo", rightFrequency: 660, isMono: false),
        TwoChannelCase(
            testDescription: "the same tone 1 dB quieter on the right is mono",
            rightAmplitude: 0.5 * pow(10, -1.0 / 20), isMono: true),
        TwoChannelCase(testDescription: "silence is mono", amplitude: 0, rightAmplitude: 0, isMono: true),
    ])
    func measuresATwoChannelFile(_ tones: TwoChannelCase) throws {
        let url = try file()
        try writeTone(
            to: url, seconds: 1, bitrate: 128_000, channels: 2, amplitude: tones.amplitude,
            rightAmplitude: tones.rightAmplitude, rightFrequency: tones.rightFrequency)

        #expect(try MonoDetector.isMono(url: url) == tones.isMono)
    }

    @Test func theSameToneOnFourLaidOutChannelsIsMono() throws {
        let url = try root.folder().appending(path: "\(UUID().uuidString).wav")
        try writeMultichannelTone(to: url, seconds: 1, channels: 4, layout: kAudioChannelLayoutTag_Quadraphonic)

        #expect(try MonoDetector.isMono(url: url))
    }

    @Test func theSameToneOnFourChannelsWithNoLayoutIsMonoOrUnsupported() throws {
        let url = try root.folder().appending(path: "\(UUID().uuidString).wav")
        try writeMultichannelTone(to: url, seconds: 1, channels: 4)

        // Without a layout the converter may refuse to mix the channels down, which the player
        // treats as unmeasured; a mix it does make reads the same tone as mono.
        do {
            #expect(try MonoDetector.isMono(url: url))
        } catch {
            #expect(error as? CaptureError == .unsupportedFormat)
        }
    }

    @Test func aCancelledMeasurementStopsDecoding() async throws {
        let url = try file()
        try writeTone(to: url, seconds: 1, bitrate: 128_000, channels: 2)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MonoDetector.measure(url: url)
        }

        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
