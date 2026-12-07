import XCTest
@testable import AnalogCore

final class RadioMultiplayerInputTests: XCTestCase {
    func testJitterReserveAndDropoutPreserveStereo() {
        var jitter = RadioSceneStreamBuffer()
        let high = SIMD2<Float>(0.5, -0.25)
        jitter.enqueue(Array(repeating: high, count: 3_000), reset: false)
        XCTAssertTrue(jitter.pop(count: 1_024).left.allSatisfy { $0 == 0 })
        jitter.enqueue(Array(repeating: high, count: 1_000), reset: false)
        for _ in 0..<3 {
            let packet = jitter.pop(count: 1_024)
            XCTAssertTrue(packet.left.allSatisfy { $0 == high.x })
            XCTAssertTrue(packet.right.allSatisfy { $0 == high.y })
        }
        let underrun = jitter.pop(count: 1_024)
        XCTAssertEqual(underrun.left[895], high.x)
        XCTAssertEqual(underrun.left[927], 0)
        XCTAssertTrue(underrun.right[928...].allSatisfy { $0 == 0 })
        jitter.enqueue(Array(repeating: high, count: 4_000), reset: false)
        jitter.enqueue([], reset: true)
        XCTAssertTrue(jitter.pop(count: 1_024).left.allSatisfy { $0 == 0 })
    }

    func testStaticClipUsesRoomSampleIndexAndLoopFlag() {
        let epoch: Int64 = 85_000_000_000_000
        let clip = RadioSceneClip(samples: [0.1, 0.2, 0.3], startSample: epoch, loops: false)
        XCTAssertEqual(clip.block(clip.samples, cursor: epoch - 1, count: 6), [0, 0.1, 0.2, 0.3, 0, 0])
        XCTAssertEqual(clip.positionSeconds(at: epoch + 300), 3.0 / 48_000)
        let looping = RadioSceneClip(samples: clip.samples, startSample: epoch)
        XCTAssertEqual(looping.block(clip.samples, cursor: epoch + 2, count: 4), [0.3, 0.1, 0.2, 0.3])
    }

    func testLiveFrameMatchesNetworkUuidAndLittleEndianTimeline() throws {
        let frame = RadioMultiplayerLiveAudioFrame(codec: .pcm16, flags: [], txId:
            try XCTUnwrap(UUID(uuidString: "00112233-4455-6677-8899-aabbccddeeff")),
            seq: 0x01020304, serverSample: 0x0102030405060708, payload: Data([0x12, 0x34]))
        let encoded = frame.encode()
        XCTAssertEqual(Array(encoded.prefix(8)), [0x41, 0x4c, 0x4d, 0x50, 1, 1, 3, 0])
        XCTAssertEqual(Array(encoded[8..<24]), [0, 17, 34, 51, 68, 85, 102, 119, 136, 153, 170, 187, 204, 221, 238, 255])
        XCTAssertEqual(Array(encoded[24..<36]), [4, 3, 2, 1, 8, 7, 6, 5, 4, 3, 2, 1])
        XCTAssertEqual(RadioMultiplayerLiveAudioFrame.decode(encoded), frame)
        XCTAssertNil(RadioMultiplayerLiveAudioFrame.decode(Data(encoded.dropLast())))
    }

    func testLateJoiningTransmitterUsesExistingDigitalLoopPhase() throws {
        let elapsed = 2_135
        let skip = [Float](repeating: 0, count: elapsed)
        let audio = [Float](repeating: 0, count: 128)

        var psk = try PSK31Transmitter()
        _ = try psk.transmit(skip)
        let continuous = try psk.transmit(audio)
        var peer = try PSK31Transmitter(elapsedAudioSamples: Int64(elapsed))
        let aligned = try peer.transmit(audio)
        // An arbitrary global phase inversion is immaterial to differential PSK.
        XCTAssertEqual(continuous.i.map(abs), aligned.i.map(abs))

        var lora = try LoRaTransmitter()
        _ = try lora.transmit(skip)
        let original = try lora.transmit(audio)
        var late = try LoRaTransmitter(elapsedAudioSamples: Int64(elapsed))
        let incoming = try late.transmit(audio)
        XCTAssertEqual(original.i, incoming.i)
        XCTAssertEqual(original.q, incoming.q)
    }
}
