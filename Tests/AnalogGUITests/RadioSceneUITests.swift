import XCTest
import SwiftUI
import AppKit
import Combine
@testable import AnalogCore
@testable import AnalogGUI

final class RadioSceneUITests: XCTestCase {
    @MainActor func testAntennaEditorFitsWithEightBands() async throws {
        var antenna = RadioAntennaPreset.airmaxYagi.settings
        for index in 1..<RadioAntennaSettings.maxBands {
            let lower = Double(100 + index * 10)
            antenna.bands.append(.init(lower, lower + 5, gainDBi: 2))
        }
        let editor = RadioAntennaEditor(antenna: .constant(antenna), frequencyHz: .constant(915e6),
                                       station: "RX1", accent: .purple)
        let host = NSHostingView(rootView: editor)
        let size = host.fittingSize
        XCTAssertEqual(size.width, 534, accuracy: 1)
        var threeBands = antenna
        threeBands.bands = Array(antenna.bands.prefix(3))
        let compactEditor = RadioAntennaEditor(antenna: .constant(threeBands), frequencyHz: .constant(915e6),
                                              station: "RX1", accent: .purple)
        let compact = NSHostingView(rootView: compactEditor)
        XCTAssertEqual(size.height, compact.fittingSize.height, accuracy: 1, "Extra bands scroll inside the editor")

        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let path = ProcessInfo.processInfo.environment["ANALINE_ANTENNA_SCREENSHOT"] {
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    @MainActor func testStationLimitsAndIndependentDemodulation() {
        let model = RadioSceneModel()
        XCTAssertEqual(model.settings.transmitters.count,RadioSceneSettings.transmitterSlots)
        XCTAssertEqual(model.settings.receivers.count, 2)
        for _ in 0..<4 { model.addRX() }
        XCTAssertEqual(model.settings.receivers.count, RadioSceneSettings.receiverSlots)
        XCTAssertEqual(Set(model.settings.transmitters.map(\.id)).count,RadioSceneSettings.transmitterSlots)
        model.configure { $0.transmitters[0].mode = .pm }
        model.configure { $0.receivers[0].mode = .lsb }
        model.configure { $0.receivers[1].mode = .cw }
        XCTAssertEqual(model.settings.transmitters[0].mode,.pm)
        XCTAssertEqual(model.settings.receivers[0].mode,.lsb)
        XCTAssertEqual(model.settings.receivers[1].mode,.cw)
        // Powering a station down leaves its slot in place.
        model.editTX(model.settings.transmitters[0].id) { $0.enabled = false }
        XCTAssertEqual(model.settings.transmitters.count,RadioSceneSettings.transmitterSlots)
        XCTAssertFalse(model.settings.transmitters[0].enabled)
        XCTAssertEqual(model.settings.transmitters.filter(\.enabled).count,RadioSceneSettings.defaultEnabledTransmitters-1)
        model.removeRX(model.settings.receivers[0].id)
        XCTAssertEqual(model.settings.receivers.count, 3)
    }
    @MainActor func testStereoScenePlaybackAndLiveConfiguration() async throws {
        #if DEBUG
        throw XCTSkip("Full scene playback uses optimized Release DSP")
        #else
        let model = RadioSceneModel(); model.muted = true; model.monitor = .all
        defer { model.pause() }
        model.play()
        guard model.clock.playing else { throw XCTSkip("No audio output: \(model.clock.status)") }
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertGreaterThan(model.clock.seconds,0.2)
        print("PROBE display ids:",model.txDisplay(model.settings.transmitters[0].id) === model.txDisplay(model.settings.transmitters[0].id), "blocks:",model.producerBlocks,"displayCount:",model.producerDisplayCount)
        if model.txDisplay(model.settings.transmitters[0].id).spectrum == nil {
            print("PROBE after 800 ms: playing=\(model.clock.playing) seconds=\(model.clock.seconds) underruns=\(model.clock.underruns) dsp=\(model.clock.processingMS) schedule=\(model.clock.scheduleMS) fifo=\(model.clock.fifoMinimum) tx=\(model.settings.transmitters.count)")
        }
        XCTAssertNotNil(model.txDisplay(model.settings.transmitters[0].id).spectrum)
        XCTAssertNotNil(model.rxDisplay(model.settings.receivers[0].id).history.image)
        model.configure { $0.transmitters[2].mode = .cw }
        model.configure { $0.receivers[1].mode = .fm }
        model.monitor = .single(model.settings.receivers[1].id)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(model.clock.playing,model.clock.status)
        model.configure { $0.transmitters[1].enabled = false }
        model.configure { $0.transmitters[2].enabled = false }
        model.monitor = .all
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.clock.playing)
        XCTAssertEqual(model.clock.underruns,0)
        model.pause(); let position = model.clock.seconds
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.clock.seconds,position)
        #endif
    }
    @MainActor func testFourReceiverRoutingAndRemoval() {
        let model = RadioSceneModel()
        model.addRX()
        model.addRX()
        let receivers = model.settings.receivers
        let frame = RadioSceneFrame(firstAudioSample: 0, transmitSpectra: [:], receptions: Dictionary(
            uniqueKeysWithValues: receivers.enumerated().map { index, rx in
                (rx.id, RadioSceneReception(samples: [Float(index)], rightSamples: [Float(index) + 0.5],
                                           spectrum: nil, environment: nil, overloaded: false, levelDB: -12))
            }
        ))
        let solo = RadioSceneMonitor.single(receivers[3].id).samples(from: frame, receivers: receivers, count: 1)
        XCTAssertEqual(solo.left, [3])
        XCTAssertEqual(solo.right, [3.5])
        model.monitor = .all
        let mixed = model.monitor.samples(from: frame, receivers: receivers, count: 1)
        XCTAssertEqual(mixed.left, [1.5])
        XCTAssertEqual(mixed.right, [2])
        model.editRX(receivers[1].id) { $0.enabled = false }
        let withoutMuted = model.monitor.samples(from: frame, receivers: model.settings.receivers, count: 1)
        XCTAssertEqual(withoutMuted.left[0], 5.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(withoutMuted.right[0], 6.5 / 3, accuracy: 1e-6)
        model.environmentRX = receivers[3].id
        XCTAssertEqual(model.environmentReceiverID, receivers[3].id)
        model.removeRX(receivers[2].id)
        let afterRemoval = model.monitor.samples(from: frame, receivers: model.settings.receivers, count: 1)
        XCTAssertEqual(afterRemoval.left, [1.5])
        XCTAssertEqual(afterRemoval.right, [2])
        model.monitor = .single(receivers[2].id)
        XCTAssertEqual(model.monitor.selectedReceiver(in: model.settings.receivers), receivers[0].id)
        XCTAssertEqual(model.environmentReceiverID, receivers[3].id)
    }

    @MainActor func testFourReceiversPlayAtFullWFMCapacity() async throws {
        #if DEBUG
        throw XCTSkip("Full scene playback uses optimized Release DSP")
        #else
        let model = RadioSceneModel()
        model.muted = true
        model.addRX()
        model.addRX()
        model.configure { settings in
            settings.propagation.groundReflection = 0.4
            settings.propagation.weather.enabled = true
            settings.propagation.weather.rainMMHour = 60
            settings.propagation.weather.clutter = 0.8
            settings.echoGain = 0.5
            for index in settings.transmitters.indices {
                settings.transmitters[index].enabled = true
                settings.transmitters[index].mode = .wfm
            }
            for index in settings.receivers.indices {
                settings.receivers[index].mode = .wfm
                settings.receivers[index].tuningHz = RadioSceneSettings.defaultFrequencyHz
            }
        }
        let ids = model.settings.receivers.map(\.id)
        model.monitor = .all
        defer { model.pause() }
        model.play()
        guard model.clock.playing else { throw XCTSkip("No audio output: \(model.clock.status)") }
        try await Task.sleep(for: .seconds(2))
        XCTAssertTrue(model.clock.playing, model.clock.status)
        XCTAssertGreaterThan(model.clock.seconds, 1)
        XCTAssertEqual(model.clock.underruns, 0)
        for id in ids {
            XCTAssertNotNil(model.rxDisplay(id).environmentHistory.image)
        }
        print("RADIO_4RX_WFM DSP \(model.clock.processingMS) ms · schedule \(model.clock.scheduleMS) ms · underruns \(model.clock.underruns)")
        #endif
    }

    @MainActor func testPlaybackReconnectsDisplayObserversAndPreservesPausedFrame() async throws {
        let model = RadioSceneModel(); model.muted = true
        let id = model.settings.transmitters[0].id
        let idleDisplay = model.txDisplay(id)
        var changes = 0
        let subscription = model.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel(); model.pause() }
        model.play()
        guard model.clock.playing else { throw XCTSkip("No audio output: \(model.clock.status)") }
        XCTAssertGreaterThan(changes,0,"Cards already on screen must reconnect when the display box changes")
        let liveDisplay = model.txDisplay(id)
        XCTAssertFalse(idleDisplay === liveDisplay)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(liveDisplay.spectrum)
        model.pause()
        XCTAssertTrue(model.txDisplay(id) === liveDisplay,"Pause must preserve the displayed RF frame")
        XCTAssertNotNil(model.txDisplay(id).spectrum)
    }
    @MainActor func testRenderEightTXTwoRX() async throws {
        let model = RadioSceneModel()
        XCTAssertEqual(model.settings.transmitters.count,RadioSceneSettings.transmitterSlots)
        let modes = RadioSceneMode.allCases
        for n in model.settings.transmitters.indices { model.configure { $0.transmitters[n].mode = modes[n % modes.count] }}
        // Tune the first receiver onto the first AM station, so the recovered
        // level below measures a live carrier instead of wherever the default
        // tuning happened to land once the rack gained its carrier spread.
        let carrier = try XCTUnwrap(model.settings.transmitters.first { $0.mode == .am }).carrierHz
        model.editRX(model.settings.receivers[0].id) { $0.mode = .am; $0.tuningHz = carrier }
        let processor = RadioSceneProcessor(startSample: 0)
        for _ in 0..<24 {
            let result = try await processor.process(settings: model.settings,clips: [:])
            model.clock.seconds = Double(result.frame.firstAudioSample)/48_000
            model.clock.processingMS = result.seconds*1000
            for (id,spectrum) in result.frame.transmitSpectra { model.txDisplay(id).apply(spectrum) }
            for (id,reception) in result.frame.receptions { model.rxDisplay(id).apply(reception,time: model.clock.seconds) }
        }
        let view = RadioSceneView(model: model).frame(width: 1200,height: 920)
            .environment(\.colorScheme,.dark).background(Color(white: 0.15))
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -10000,y: -10000,width: 1200,height: 920),styleMask: [.borderless],backing: .buffered,defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host; host.frame = NSRect(x: 0,y: 0,width: 1200,height: 920)
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds,to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png,properties: [:]))
        let sceneOut = URL(fileURLWithPath: "/tmp/analine-radio-scene.png")
        if (try? data.write(to: sceneOut)) == nil {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("analine-radio-scene-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: fallback) }
            try data.write(to: fallback)
        }
        window.close()
        XCTAssertEqual(model.settings.transmitters.count,RadioSceneSettings.transmitterSlots)
        XCTAssertNotNil(model.rxDisplay(model.settings.receivers[1].id).history.image)
        let first = model.rxDisplay(model.settings.receivers[0].id)
        XCTAssertGreaterThan(first.levelDB,-60,"An AM receiver on a live carrier must report recovered audio")
        XCTAssertEqual(first.scope.count,RadioSceneRXDisplay.scopeColumns)
        XCTAssertTrue(first.scope.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertNotNil(first.environmentHistory.image,"The wideband environment tap must be measured before tuning")
        XCTAssertEqual(first.environmentHistory.width,1024)
    }
    @MainActor func testEnvironmentReceiverSelectionAndZoomCrop() {
        let model = RadioSceneModel()
        let first = model.settings.receivers[0].id, second = model.settings.receivers[1].id
        XCTAssertEqual(model.environmentReceiverID,first)
        model.environmentRX = second
        XCTAssertEqual(model.environmentReceiverID,second)
        model.removeRX(second)
        XCTAssertEqual(model.environmentReceiverID,first,"Removing RX 2 must fall back to RX 1")
        model.removeRX(first)
        XCTAssertNil(model.environmentReceiverID)

        let history = TVSpectrumHistory(width: 128)
        history.update(TVSpectrum(sampleRate: 768_000,centerHz: 0,
            powerDB: (0..<256).map { Float($0)/2-100 }),time: 0)
        XCTAssertNotNil(history.image)
        XCTAssertNotNil(history.croppedImage(lowerHz: -384_000,upperHz: 384_000))
        XCTAssertEqual(history.columnRange(lowerHz: -384_000,upperHz: 384_000).lowerBound,0,accuracy: 0.001)
        XCTAssertEqual(history.columnRange(lowerHz: -384_000,upperHz: 384_000).upperBound,1,accuracy: 0.001)
        XCTAssertEqual(history.columnRange(lowerHz: 0,upperHz: 192_000).lowerBound,0.5,accuracy: 0.01)
        XCTAssertEqual(history.columnRange(lowerHz: 0,upperHz: 192_000).upperBound,0.75,accuracy: 0.01)
        XCTAssertEqual(history.croppedImage(lowerHz: 0,upperHz: 192_000)?.width,32)
        history.reset()
        XCTAssertNil(history.image)
        XCTAssertTrue(history.trace.isEmpty)
    }
    @MainActor func testMatchDigitalTransmitterSetsDialAndFT8Profile() {
        let model = RadioSceneModel()
        let txID = model.settings.transmitters[0].id
        let rxID = model.settings.receivers[1].id
        let dial = 14_074_000.0
        model.editTX(txID) {
            $0.mode = .ft8
            $0.carrierHz = dial
            $0.parameters.ft8.speedMode = .wsjt
        }
        model.editRX(rxID) { $0.parameters.ft8.speedMode = .fast }
        model.matchAmateurTransmitter(txID, to: rxID)
        let rx = model.settings.receivers[1]
        XCTAssertEqual(rx.mode, .ft8)
        XCTAssertEqual(rx.tuningHz, dial)
        XCTAssertEqual(rx.parameters.ft8.speedMode, .wsjt)
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx), (dial + 200)...(dial + 3500))
    }

    @MainActor func testReceiverBandBracketMatchesDemodulation() {
        var rx = RadioSceneRX(); rx.tuningHz = 100_010_000
        rx.mode = .usb; rx.parameters.ssb.audioBandwidthHz = 3_000
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).lowerBound,100_010_200,accuracy: 0.001)
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).upperBound,100_013_000,accuracy: 0.001)
        rx.mode = .lsb
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).lowerBound,100_007_000,accuracy: 0.001)
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).upperBound,100_009_800,accuracy: 0.001)
        rx.mode = .cw; rx.parameters.cw.receiveBandwidthHz = 800
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).lowerBound,100_009_600,accuracy: 0.001)
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).upperBound,100_010_400,accuracy: 0.001)
        rx.mode = .am; rx.parameters.am.audioBandwidthHz = 5_000
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).lowerBound,100_002_500,accuracy: 0.001)
        XCTAssertEqual(RadioSceneMarkerOverlay.band(rx).upperBound,100_017_500,accuracy: 0.001)
    }
    @MainActor func testEnvelopeAndLevelReset() {
        let display = RadioSceneRXDisplay()
        display.apply(RadioSceneReception(samples: [0,1,0,-1,0,0.5],spectrum: nil,environment: nil,overloaded: true,levelDB: -6),time: 0)
        XCTAssertEqual(display.levelDB,-6)
        XCTAssertTrue(display.overloaded)
        XCTAssertEqual(display.scope.count,RadioSceneRXDisplay.scopeColumns)
        XCTAssertEqual(display.scope.max(),1)
        display.clear()
        XCTAssertEqual(display.levelDB,-100)
        XCTAssertTrue(display.scope.isEmpty)
        XCTAssertFalse(display.overloaded)
        XCTAssertEqual(RadioSceneRXDisplay.envelope([],columns: 4),[])
        XCTAssertEqual(RadioSceneRXDisplay.envelope([0.2,0.8,0.4,0.6],columns: 2),[0.8,0.6])
    }
    @MainActor func testImportedSourceSeekUpdatesClipPosition() {
        let model = RadioSceneModel()
        let txID = model.settings.transmitters[0].id
        let tenSeconds = [Float](repeating: 0.25, count: 48_000 * 10)
        model.setSource(txID, samples: tenSeconds, name: "demo.wav")
        model.clock.seconds = 2.0
        model.seekSource(txID, toSeconds: 6.5)
        let clip = try! XCTUnwrap(model.clips[txID])
        XCTAssertEqual(clip.durationSeconds, 10.0, accuracy: 0.001)
        XCTAssertEqual(clip.positionSeconds(at: Int64(model.clock.seconds * 48_000)), 6.5, accuracy: 0.01)
    }

    @MainActor func testSoloIsolatesTransmittersWithoutMutatingPowerSwitches() {
        let model = RadioSceneModel()
        let ch1 = model.settings.transmitters[0].id
        let ch2 = model.settings.transmitters[1].id
        let ch6 = model.settings.transmitters[5].id // initially powered off
        XCTAssertTrue(model.settings.transmitters[0].enabled)
        XCTAssertTrue(model.settings.transmitters[1].enabled)
        XCTAssertFalse(model.settings.transmitters[5].enabled)

        model.toggleSolo(ch6)
        XCTAssertTrue(model.isSoloed(ch6))
        XCTAssertFalse(model.isEffectivelyOnAir(model.settings.transmitters[0]))
        XCTAssertTrue(model.isEffectivelyOnAir(model.settings.transmitters[5]))
        XCTAssertEqual(model.effectiveSettings.transmitters.filter(\.enabled).map(\.id), [ch6])
        // Underlying power switches remain untouched across 16 slots
        XCTAssertEqual(model.settings.transmitters.count, RadioSceneSettings.transmitterSlots)
        XCTAssertTrue(model.settings.transmitters[0].enabled)
        XCTAssertFalse(model.settings.transmitters[5].enabled)

        model.toggleSolo(ch2)
        XCTAssertEqual(Set(model.effectiveSettings.transmitters.filter(\.enabled).map(\.id)), [ch2, ch6])

        model.clearSolo()
        XCTAssertTrue(model.soloedTX.isEmpty)
        XCTAssertTrue(model.isEffectivelyOnAir(model.settings.transmitters[0]))
        XCTAssertFalse(model.isEffectivelyOnAir(model.settings.transmitters[5]))
        _ = ch1
    }

    @MainActor func testPausedMarkerSignalFiresOnFrequencyChangeButSkipsPowerFader() {
        let model = RadioSceneModel()
        var markerUpdates = 0
        let sub = model.markerSignal.objectWillChange.sink { markerUpdates += 1 }
        defer { sub.cancel() }

        let tx0 = model.settings.transmitters[0].id
        model.editTX(tx0) { $0.powerDBm = 34 }
        XCTAssertEqual(markerUpdates, 0, "Fader moves do not shift carrier or passband markers")

        model.editTX(tx0) { $0.carrierHz += 5_000 }
        XCTAssertEqual(markerUpdates, 1, "Paused TX frequency move must immediately refresh waterfall markers")

        let rx0 = model.settings.receivers[0].id
        model.editRX(rx0) { $0.parameters.am.audioBandwidthHz = 8_000 }
        XCTAssertEqual(markerUpdates, 2, "Paused RX bandwidth resize must immediately refresh passband brackets")
    }

    func testWAVRecorderWritesStereoAudioFrames() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-radio-rec-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let recorder = try RadioSceneWAVRecorder(url: url)
        let left = (0..<1024).map { Float(0.4 * sin(2 * Double.pi * Double($0) / 64.0)) }
        let right = (0..<1024).map { Float(0.25 * cos(2 * Double.pi * Double($0) / 64.0)) }
        for _ in 0..<10 {
            recorder.append(left: left, right: right)
        }
        XCTAssertEqual(recorder.writtenSamples, 10_240)

        await withCheckedContinuation { continuation in
            recorder.finish { _ in continuation.resume() }
        }

        let decoded = try RadioAudioFile.read(url)
        XCTAssertEqual(decoded.count, 10_240, accuracy: 64)
    }

    @MainActor func testRenderThreeAndFourReceiverWorkspaces() async throws {
        try await renderReceiverWorkspace(count: 3)
        try await renderReceiverWorkspace(count: 4)
    }

    @MainActor private func renderReceiverWorkspace(count: Int) async throws {
        let preview = PreviewModel()
        preview.tool = .radio
        for _ in 2..<count { preview.radio.addRX() }
        preview.radio.monitor = .all
        preview.radio.environmentRX = preview.radio.settings.receivers.last?.id
        let processor = RadioSceneProcessor(startSample: 0)
        for _ in 0..<12 {
            let result = try await processor.process(settings: preview.radio.settings, clips: [:])
            preview.radio.clock.seconds = Double(result.frame.firstAudioSample) / 48_000
            preview.radio.clock.processingMS = result.seconds * 1000
            for (id, spectrum) in result.frame.transmitSpectra { preview.radio.txDisplay(id).apply(spectrum) }
            for (id, reception) in result.frame.receptions { preview.radio.rxDisplay(id).apply(reception, time: preview.radio.clock.seconds) }
        }
        let view = ContentView(languageStore: LanguageStore(), model: preview)
            .frame(width: 1200, height: 1200)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1200, height: 1200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 1200)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let workspaceOut = URL(fileURLWithPath: "/tmp/analine-radio-\(count)-rx-layout.png")
        if (try? data.write(to: workspaceOut)) == nil {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("analine-radio-workspace-\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: fallback) }
            try data.write(to: fallback)
        }
        window.close()
    }

    @MainActor func testRadioSessionSaveAndRestorePreservesFullSceneState() throws {
        let model = RadioSceneModel()
        model.configure { s in
            s.ambientNoiseDBmPerHz = -146
            s.echoGain = 0.35
            s.propagation.dimension = .twoD
            s.propagation.ridgeEnabled = true
            s.transmitters[0].mode = .ft8
            s.transmitters[0].carrierHz = 50_313_000
            s.transmitters[0].parameters.ft8.message = "CQ BG1ANA OM89"
            s.transmitters[1].mode = .pocsag
            s.transmitters[1].carrierHz = 152_480_000
            s.transmitters[1].parameters.pocsag.ric = 1_234_560
            s.receivers[0].mode = .ft8
            s.receivers[0].tuningHz = 50_313_000
        }
        model.addRX()
        model.toggleSolo(model.settings.transmitters[0].id)
        model.monitor = .all
        model.volume = 0.65
        model.muted = true

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-radio-session-\(UUID().uuidString).analine")
        defer { try? FileManager.default.removeItem(at: url) }

        try model.writeSession(to: url)
        XCTAssertEqual(RadioSessionDocument.peekFormat(at: url), RadioSessionDocument.expectedFormat)

        let restored = RadioSceneModel()
        let doc = try RadioSessionDocument.read(from: url)
        try restored.restoreSession(doc, from: url)

        XCTAssertEqual(restored.settings, model.settings)
        XCTAssertEqual(restored.soloedTX, model.soloedTX)
        XCTAssertEqual(restored.monitor, .all)
        XCTAssertEqual(restored.volume, 0.65, accuracy: 0.001)
        XCTAssertEqual(restored.muted, true)
        XCTAssertEqual(restored.sessionURL, url)
    }

    @MainActor func testRadioSessionBackwardCompatibleWithLegacyMissingModeParameters() throws {
        let model = RadioSceneModel()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-legacy-session-\(UUID().uuidString).analine")
        defer { try? FileManager.default.removeItem(at: url) }

        try model.writeSession(to: url)
        let rawData = try Data(contentsOf: url)
        var root = try XCTUnwrap(try JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        root.removeValue(forKey: "environmentRX")
        if var settings = root["settings"] as? [String: Any] {
            let stripNewModes: ([[String: Any]]) -> [[String: Any]] = { list in
                list.map { item in
                    var m = item
                    if var params = m["parameters"] as? [String: Any] {
                        for key in ["vsb", "nbfm", "pwm", "ppm", "ft8", "c4fm"] {
                            params.removeValue(forKey: key)
                        }
                        m["parameters"] = params
                    }
                    return m
                }
            }
            if let txs = settings["transmitters"] as? [[String: Any]] {
                settings["transmitters"] = stripNewModes(txs)
            }
            if let rxs = settings["receivers"] as? [[String: Any]] {
                settings["receivers"] = stripNewModes(rxs)
            }
            root["settings"] = settings
        }
        let legacyData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        try legacyData.write(to: url)

        let doc = try RadioSessionDocument.read(from: url)
        let restored = RadioSceneModel()
        try restored.restoreSession(doc, from: url)
        XCTAssertEqual(restored.settings.transmitters.count, RadioSceneSettings.transmitterSlots)
        XCTAssertEqual(restored.settings.receivers[0].parameters.vsb, VSBSettings())
        XCTAssertEqual(restored.settings.receivers[0].parameters.nbfm, NBFMSettings())
        XCTAssertEqual(restored.settings.receivers[0].parameters.pwm, PWMSettings())
        XCTAssertEqual(restored.settings.receivers[0].parameters.ppm, PPMSettings())
    }

    @MainActor func testSyncReceiverMatchesModeAndParametersAndSessionDirtyTracksEdits() throws {
        let model = RadioSceneModel()
        XCTAssertFalse(model.sessionState.dirty)

        let txID = model.settings.transmitters[0].id
        let rxID = model.settings.receivers[1].id
        model.editTX(txID) { tx in
            tx.mode = .lora
            tx.carrierHz = 433_920_000
            tx.parameters.lora.spreadingFactor = .sf9
            tx.parameters.lora.bandwidth = .bw64k
        }
        XCTAssertTrue(model.sessionState.dirty)

        // Frequency-only sync leaves RX mode untouched
        model.syncReceiver(rxID, to: txID, matchMode: false)
        XCTAssertEqual(model.settings.receivers[1].tuningHz, 433_920_000)
        XCTAssertNotEqual(model.settings.receivers[1].mode, .lora)

        // Full sync matches mode, frequency, and mode-specific parameters
        model.syncReceiver(rxID, to: txID, matchMode: true)
        XCTAssertEqual(model.settings.receivers[1].mode, .lora)
        XCTAssertEqual(model.settings.receivers[1].tuningHz, 433_920_000)
        XCTAssertEqual(model.settings.receivers[1].parameters.lora.spreadingFactor, .sf9)
        XCTAssertEqual(model.settings.receivers[1].parameters.lora.bandwidth, .bw64k)

        // Saving session clears dirty flag
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-dirty-test-\(UUID().uuidString).analine")
        defer { try? FileManager.default.removeItem(at: url) }
        try model.writeSession(to: url)
        XCTAssertFalse(model.sessionState.dirty)

        // Resetting a TX restores default mode/power and marks session dirty again
        model.editTX(txID) { $0.powerDBm = 22 }
        model.resetTX(txID)
        XCTAssertEqual(model.settings.transmitters[0].id, txID)
        XCTAssertEqual(model.settings.transmitters[0].mode, .am)
        XCTAssertEqual(model.settings.transmitters[0].powerDBm, RadioRFCalibration.defaultTXPowerDBm)
        XCTAssertTrue(model.sessionState.dirty)
    }

    @MainActor func testPanoramaViewportTrackpadZoomAndPanMath() {
        let full = RadioSceneSettings.sampleRate // 768 kHz

        // Cursor-anchored pinch at 75% width (+192 kHz at 1×) keeps +192 kHz pinned under 75% at 2×
        let zoomed = RadioPanoramaViewport.zoomAnchored(
            currentZoom: 1.0,
            currentPanHz: 0,
            factor: 2.0,
            anchorFraction: 0.75,
            fullSpanHz: full
        )
        XCTAssertEqual(zoomed.zoom, 2.0, accuracy: 1e-6)
        let newSpan = full / zoomed.zoom
        let freqAtAnchor = zoomed.panHz + (0.75 - 0.5) * newSpan
        XCTAssertEqual(freqAtAnchor, 192_000, accuracy: 1e-3)

        // Zooming back out to 1× automatically recenters pan to 0 Hz
        let zoomedOut = RadioPanoramaViewport.zoomAnchored(
            currentZoom: zoomed.zoom,
            currentPanHz: zoomed.panHz,
            factor: 0.25,
            anchorFraction: 0.75,
            fullSpanHz: full
        )
        XCTAssertEqual(zoomedOut.zoom, 1.0, accuracy: 1e-6)
        XCTAssertEqual(zoomedOut.panHz, 0.0, accuracy: 1e-6)

        // Horizontal trackpad pan shifts viewport proportionally and clamps to ±(full/2 - span/2)
        let pannedLeft = RadioPanoramaViewport.panByPixels(
            deltaX: -100,
            width: 400,
            currentZoom: 2.0,
            currentPanHz: 0,
            fullSpanHz: full
        )
        XCTAssertEqual(pannedLeft, 96_000, accuracy: 1e-3) // +25% of 384 kHz span

        let clampedEdge = RadioPanoramaViewport.panByPixels(
            deltaX: -10_000,
            width: 400,
            currentZoom: 2.0,
            currentPanHz: 0,
            fullSpanHz: full
        )
        XCTAssertEqual(clampedEdge, 192_000, accuracy: 1e-3)

        // 1× horizontal swipe tunes RX center frequency directly and clamps to valid band
        let tuned = RadioPanoramaViewport.tuneByPixels(
            deltaX: -40,
            width: 400,
            currentTuningHz: 100_000_000,
            spanHz: full
        )
        XCTAssertEqual(tuned, 100_076_800, accuracy: 1e-3)

        // Smart magnify toggles 1× -> 4× anchored, then back to 1× centered
        let smartIn = RadioPanoramaViewport.smartToggleZoom(
            currentZoom: 1.0,
            currentPanHz: 0,
            anchorFraction: 0.25,
            fullSpanHz: full
        )
        XCTAssertEqual(smartIn.zoom, 4.0, accuracy: 1e-6)
        let smartAnchorFreq = smartIn.panHz + (0.25 - 0.5) * (full / smartIn.zoom)
        XCTAssertEqual(smartAnchorFreq, -192_000, accuracy: 1e-3)

        let smartOut = RadioPanoramaViewport.smartToggleZoom(
            currentZoom: smartIn.zoom,
            currentPanHz: smartIn.panHz,
            anchorFraction: 0.25,
            fullSpanHz: full
        )
        XCTAssertEqual(smartOut.zoom, 1.0, accuracy: 1e-6)
        XCTAssertEqual(smartOut.panHz, 0.0, accuracy: 1e-6)
    }

    @MainActor func testFreePanoramaProbeObservesDisjointBandIndependentlyOfReceivers() async throws {
        let model = RadioSceneModel()
        model.configure { s in
            for i in s.transmitters.indices { s.transmitters[i].enabled = false }
            s.transmitters[0].enabled = true
            s.transmitters[0].mode = .am
            s.transmitters[0].carrierHz = 433_920_000
            s.transmitters[0].powerDBm = 46
            s.receivers[0].tuningHz = 100_000_000
            s.receivers[1].tuningHz = 100_000_000
            s.ambientNoiseDBmPerHz = -184
        }
        model.setEnvironmentFreeMode(true)
        model.editPanoramaProbe { p in
            p.centerHz = 433_920_000
            p.positionKm = 0
            p.positionYKm = 0
        }
        XCTAssertTrue(model.settings.panoramaProbe.enabled)
        XCTAssertEqual(model.settings.receivers[0].tuningHz, 100_000_000, "Free panorama must not alter RX tuning")

        let processor = RadioSceneProcessor(startSample: 0)
        var measuredFree: TVSpectrum?
        var measuredRX0: TVSpectrum?
        for _ in 0..<9 {
            let f = try await processor.process(settings: model.settings, clips: [:]).frame
            if let s = f.freePanorama { measuredFree = s }
            if let e = f.receptions[model.settings.receivers[0].id]?.environment { measuredRX0 = e }
        }
        let freeSpec = try XCTUnwrap(measuredFree)
        let rx0Env = try XCTUnwrap(measuredRX0)
        XCTAssertEqual(freeSpec.centerHz, 433_920_000, accuracy: 1)
        let freePeak = freeSpec.powerDB.max() ?? -120
        let rx0Peak = rx0Env.powerDB.max() ?? -120
        XCTAssertGreaterThan(freePeak, rx0Peak + 20, "Free panorama at 433.92 MHz must detect TX energy absent from RX at 100 MHz")

        // Works even with zero receivers present
        var zeroRX = model.settings
        zeroRX.receivers = []
        let zeroProcessor = RadioSceneProcessor(startSample: 0)
        let zeroFrame = try await zeroProcessor.process(settings: zeroRX, clips: [:]).frame
        XCTAssertNotNil(zeroFrame.freePanorama)
        XCTAssertTrue(zeroFrame.receptions.isEmpty)
    }

    @MainActor func testEightInterferersLimitKindsDSPAndSessionPersistence() async throws {
        let model = RadioSceneModel()
        model.configure { s in
            for i in s.transmitters.indices { s.transmitters[i].enabled = false }
            s.receivers[0].tuningHz = 145_000_000
            s.ambientNoiseDBmPerHz = -184
        }

        // Add up to the hard limit of 8 interferers across all 6 waveforms
        let kinds: [RadioInterfererKind] = [.cwTone, .bandNoise, .sweepChirp, .pulseRadar, .combSpurs, .broadbandImpulse, .cwTone, .bandNoise]
        for kind in kinds {
            XCTAssertNotNil(model.addInterferer(kind: kind, nearHz: 145_000_000))
        }
        XCTAssertEqual(model.settings.interferers.count, RadioSceneSettings.interfererSlots)
        XCTAssertNil(model.addInterferer(kind: .cwTone), "Must cap independent interferers at 8 slots")

        var tooMany = model.settings
        tooMany.interferers.append(RadioSceneInterferer())
        XCTAssertThrowsError(try tooMany.validate(), "Core validation must reject more than 8 interferers")

        // Run DSP with all 8 interferers active and confirm strong RF energy enters RX1's window
        let processor = RadioSceneProcessor(startSample: 0)
        var measuredEnv: TVSpectrum?
        for _ in 0..<9 {
            let f = try await processor.process(settings: model.settings, clips: [:]).frame
            if let e = f.receptions[model.settings.receivers[0].id]?.environment { measuredEnv = e }
        }
        let rx0Env = try XCTUnwrap(measuredEnv)
        XCTAssertGreaterThan(rx0Env.powerDB.max() ?? -140, -90, "Active interferers must inject measurable RF power into RX")

        // Save and restore session with 8 interferers + free panorama probe enabled
        model.setEnvironmentFreeMode(true)
        model.editPanoramaProbe { $0.centerHz = 145_050_000; $0.positionKm = 1.2 }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-jam-free-\(UUID().uuidString).analine")
        defer { try? FileManager.default.removeItem(at: url) }
        try model.writeSession(to: url)

        let restored = RadioSceneModel()
        let doc = try RadioSessionDocument.read(from: url)
        try restored.restoreSession(doc, from: url)
        XCTAssertEqual(restored.settings.interferers.count, 8)
        XCTAssertEqual(restored.settings.interferers, model.settings.interferers)
        XCTAssertTrue(restored.environmentFreeMode)
        XCTAssertEqual(restored.settings.panoramaProbe.centerHz, 145_050_000, accuracy: 1)
        XCTAssertEqual(restored.settings.panoramaProbe.positionKm, 1.2, accuracy: 0.01)
    }

    func testWebSDRProxyParsingAndURLSessionConfiguration() throws {
        // HTTP, HTTPS, SOCKS5, credentials, and host:port shorthand
        let http = try XCTUnwrap(RadioProxyEndpoint.parse("http://127.0.0.1:7890"))
        XCTAssertEqual(http.scheme, .http)
        XCTAssertEqual(http.host, "127.0.0.1")
        XCTAssertEqual(http.port, 7890)
        XCTAssertNil(http.username)

        let https = try XCTUnwrap(RadioProxyEndpoint.parse("https://proxy.example.com:8443"))
        XCTAssertEqual(https.scheme, .https)
        XCTAssertEqual(https.port, 8443)

        let socks = try XCTUnwrap(RadioProxyEndpoint.parse("socks5h://alice:s3cr3t@127.0.0.1:1080"))
        XCTAssertEqual(socks.scheme, .socks5)
        XCTAssertEqual(socks.host, "127.0.0.1")
        XCTAssertEqual(socks.port, 1080)
        XCTAssertEqual(socks.username, "alice")
        XCTAssertEqual(socks.password, "s3cr3t")

        let shorthand = try XCTUnwrap(RadioProxyEndpoint.parse("127.0.0.1:7891"))
        XCTAssertEqual(shorthand.scheme, .http)
        XCTAssertEqual(shorthand.port, 7891)

        XCTAssertNil(RadioProxyEndpoint.parse(""))
        XCTAssertNil(RadioProxyEndpoint.parse("127.0.0.1")) // missing port
        XCTAssertNil(RadioProxyEndpoint.parse("ftp://127.0.0.1:21"))

        let defaultURL = try XCTUnwrap(URL(string: "https://cdn.aethersdr.com/kiwi.json"))
        let httpConfig = RadioNetworkConfigSnapshot(proxyMode: .custom, customProxy: http, kiwiDirectoryURL: defaultURL)
            .makeURLSessionConfiguration()
        let httpDict = try XCTUnwrap(httpConfig.connectionProxyDictionary)
        XCTAssertEqual(httpDict["HTTPEnable"] as? Int, 1)
        XCTAssertEqual(httpDict["HTTPProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(httpDict["HTTPPort"] as? Int, 7890)
        XCTAssertEqual(httpDict["HTTPSEnable"] as? Int, 1)

        let socksConfig = RadioNetworkConfigSnapshot(proxyMode: .custom, customProxy: socks, kiwiDirectoryURL: defaultURL)
            .makeURLSessionConfiguration()
        let socksDict = try XCTUnwrap(socksConfig.connectionProxyDictionary)
        XCTAssertEqual(socksDict["SOCKSEnable"] as? Int, 1)
        XCTAssertEqual(socksDict["SOCKSProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(socksDict["SOCKSPort"] as? Int, 1080)
        XCTAssertEqual(socksDict["SOCKSUser"] as? String, "alice")
        XCTAssertEqual(socksDict["SOCKSPassword"] as? String, "s3cr3t")

        let directConfig = RadioNetworkConfigSnapshot(proxyMode: .direct, customProxy: http, kiwiDirectoryURL: defaultURL)
            .makeURLSessionConfiguration()
        XCTAssertTrue((directConfig.connectionProxyDictionary ?? [:]).isEmpty)
    }

    func testKiwiDirectoryJSONParsingAndAPIPolicyFiltering() throws {
        let json = """
        [
          {
            "name": "Tokyo HF Kiwi",
            "url": "http://jp-kiwi.example.net:8073",
            "loc": "Tokyo, JP",
            "ant": "Wellbrook Loop",
            "bands": "0-30000000",
            "users": 1,
            "users_max": 4,
            "snr": "28,24",
            "offline": "no",
            "api_policy": "allow"
          },
          {
            "name": "Zurich Web-888",
            "host": "zh-888.example.ch",
            "port": 8073,
            "sdr_hw": "Web-888 SDR",
            "loc": "Zurich, CH",
            "users": 2,
            "users_max": 13,
            "snr": 32,
            "api_allowed": true
          },
          {
            "name": "Blocked Policy Kiwi",
            "url": "http://blocked.example.org:8073",
            "users": 0,
            "users_max": 4,
            "api_policy": "deny"
          },
          {
            "name": "Password Locked Kiwi",
            "url": "http://locked.example.org:8073",
            "users": 0,
            "users_max": 4,
            "password_required": true
          },
          {
            "name": "Offline Station",
            "url": "http://offline.example.org:8073",
            "users": 0,
            "users_max": 4,
            "offline": true
          }
        ]
        """
        let parsed = try RadioWebSDRDirectoryParser.parseKiwiJSON(Data(json.utf8))
        XCTAssertEqual(parsed.count, 5)

        // Highest SNR open server sorts first (Zurich Web-888, snr 32 > Tokyo Kiwi, snr 28)
        XCTAssertEqual(parsed[0].name, "Zurich Web-888")
        XCTAssertEqual(parsed[0].platform, .web888)
        XCTAssertTrue(parsed[0].allowsThirdPartyAPI)
        XCTAssertTrue(parsed[0].hasFreeSlot)

        let tokyo = try XCTUnwrap(parsed.first { $0.name == "Tokyo HF Kiwi" })
        XCTAssertEqual(tokyo.platform, .kiwiSDR)
        XCTAssertEqual(tokyo.host, "jp-kiwi.example.net")
        XCTAssertEqual(tokyo.port, 8073)
        XCTAssertEqual(tokyo.snr ?? 0, 28, accuracy: 0.01)
        XCTAssertTrue(tokyo.allowsThirdPartyAPI)

        let blocked = try XCTUnwrap(parsed.first { $0.name == "Blocked Policy Kiwi" })
        XCTAssertFalse(blocked.allowsThirdPartyAPI)

        let locked = try XCTUnwrap(parsed.first { $0.name == "Password Locked Kiwi" })
        XCTAssertFalse(locked.allowsThirdPartyAPI)

        let offline = try XCTUnwrap(parsed.first { $0.name == "Offline Station" })
        XCTAssertTrue(offline.offline)
        XCTAssertFalse(offline.hasFreeSlot)

        // Manual endpoint parsing
        let manual = try XCTUnwrap(RadioWebSDRDirectoryParser.parseManualEndpoint("https://phantom.example.com/sdr", defaultPort: 8901))
        XCTAssertEqual(manual.host, "phantom.example.com")
        XCTAssertEqual(manual.port, 443)
        XCTAssertTrue(manual.useTLS)
        XCTAssertEqual(manual.path, "/sdr")
    }

    func testWebSDRBinaryProtocolCodecsAndExternalIQInjection() throws {
        // 1. KiwiSDR /SND binary IQ frame (BE + LE + ADPCM rejection)
        var kiwiBE = Data([0x53, 0x4E, 0x44, KiwiSNDFrameParser.flagStereoIQ]) // "SND", stereo/IQ BE
        kiwiBE.append(contentsOf: [0x2A, 0x00, 0x00, 0x00]) // seq = 42 LE
        kiwiBE.append(contentsOf: [0x02, 0x3A]) // s-meter raw = 570 -> -70.0 dBm
        kiwiBE.append(contentsOf: [UInt8](repeating: 0, count: 10)) // 10-byte GPS header
        // Sample 0: I = +16384 (0x4000), Q = -16384 (0xC000)
        kiwiBE.append(contentsOf: [0x40, 0x00, 0xC0, 0x00])
        let parsedBE = try XCTUnwrap(KiwiSNDFrameParser.parse(kiwiBE, expectIQ: true))
        XCTAssertEqual(parsedBE.sequence, 42)
        XCTAssertEqual(parsedBE.sMeterDBm, -70.0, accuracy: 0.05)
        XCTAssertEqual(parsedBE.i.count, 1)
        XCTAssertEqual(parsedBE.i[0], 0.5, accuracy: 1e-4)
        XCTAssertEqual(parsedBE.q[0], -0.5, accuracy: 1e-4)

        // Little-endian Kiwi IQ frame
        var kiwiLE = kiwiBE
        kiwiLE[3] = KiwiSNDFrameParser.flagStereoIQ | KiwiSNDFrameParser.flagLittleEndian
        kiwiLE[20] = 0x00; kiwiLE[21] = 0x40
        kiwiLE[22] = 0x00; kiwiLE[23] = 0xC0
        let parsedLE = try XCTUnwrap(KiwiSNDFrameParser.parse(kiwiLE, expectIQ: true))
        XCTAssertEqual(parsedLE.i[0], 0.5, accuracy: 1e-4)
        XCTAssertEqual(parsedLE.q[0], -0.5, accuracy: 1e-4)

        // Compressed ADPCM frame must be rejected for IQ mode
        var kiwiCompressed = kiwiBE
        kiwiCompressed[3] = KiwiSNDFrameParser.flagCompressed
        XCTAssertNil(KiwiSNDFrameParser.parse(kiwiCompressed, expectIQ: true))

        // 2. SpyServer protocol header + IQ decoding (INT16 & FLOAT)
        let hello = SpyServerProtocol.encodeHello(clientName: "AnaLine")
        XCTAssertEqual(hello.count, 12 + "AnaLine".utf8.count)
        let setFreq = SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingIQFrequency, value: 14_074_000)
        XCTAssertEqual(setFreq.count, 16)

        var spyBody = Data()
        var i16: Int16 = 8192
        var q16: Int16 = -8192
        withUnsafeBytes(of: &i16) { spyBody.append(contentsOf: $0) }
        withUnsafeBytes(of: &q16) { spyBody.append(contentsOf: $0) }
        let (spyI, spyQ) = try XCTUnwrap(SpyServerProtocol.decodeIQ(type: SpyServerProtocol.msgTypeInt16IQ, body: spyBody))
        XCTAssertEqual(spyI[0], 0.25, accuracy: 1e-4)
        XCTAssertEqual(spyQ[0], -0.25, accuracy: 1e-4)

        // 3. RTL-TCP command encoding & uint8 IQ decoding
        let rtlCmd = RTLTCPProtocol.encodeCommand(0x01, value: 145_000_000)
        XCTAssertEqual(rtlCmd.count, 5)
        XCTAssertEqual(rtlCmd[0], 0x01)
        let (rtlI, rtlQ) = RTLTCPProtocol.decodeUInt8IQ(Data([255, 0]))
        XCTAssertEqual(rtlI[0], 1.0, accuracy: 0.01)
        XCTAssertEqual(rtlQ[0], -1.0, accuracy: 0.01)

        // 4. Whole-environment external IQ injection:
        //    - Local TX on air at 14.200 MHz must be completely bypassed
        //    - RX1 (14.200 MHz) receives the 1 kHz USB tone at center
        //    - RX2 (14.202 MHz, +2 kHz offset inside the same 12 kS/s IQ stream) receives the 3 kHz tone shifted to 1 kHz
        //    - Panorama environment spectrum spans the exact 12 kHz native IQ window (1× = full IQ window, 16× = 750 Hz)
        let buffer = RadioExternalIQBuffer()
        let iqRate = 12_000.0
        let totalIn = 6_000 // 0.5 seconds of 12 kS/s IQ
        var srcI = [Float](repeating: 0, count: totalIn)
        var srcQ = [Float](repeating: 0, count: totalIn)
        for n in 0..<totalIn {
            let ph1 = 2.0 * Double.pi * 1_000.0 * Double(n) / iqRate
            let ph2 = 2.0 * Double.pi * 3_000.0 * Double(n) / iqRate
            srcI[n] = 0.4 * Float(cos(ph1) + cos(ph2))
            srcQ[n] = 0.4 * Float(sin(ph1) + sin(ph2))
        }
        buffer.push(i: srcI, q: srcQ, sampleRate: iqRate)
        let nativeSnap = try XCTUnwrap(buffer.nativeSpectrumWindow())
        XCTAssertEqual(nativeSnap.rate, 12_000.0, accuracy: 0.1)
        XCTAssertEqual(nativeSnap.i.count, 2048)

        var settings = RadioSceneSettings.defaultScene()
        // Keep TX0 enabled at full power to prove whole-environment external IQ completely bypasses local TXs
        settings.transmitters[0].enabled = true
        settings.transmitters[0].carrierHz = 14_200_000
        settings.ambientNoiseDBmPerHz = -200
        settings.receivers[0].mode = .usb
        settings.receivers[0].tuningHz = 14_200_000
        settings.receivers[1].mode = .usb
        settings.receivers[1].tuningHz = 14_202_000
        let rx0ID = settings.receivers[0].id
        let rx1ID = settings.receivers[1].id

        var engine = RadioSceneEngine()
        var rx0Peak: Float = -120
        var rx1Peak: Float = -120
        var measuredEnv: TVSpectrum?
        for block in 0..<9 {
            let (i768, q768) = buffer.popResampled(outputCount: 16_384, targetRate: RadioSceneSettings.sampleRate)
            let chunk = RadioExternalIQChunk(
                i: i768, q: q768,
                centerHz: 14_200_000,
                nativeI: nativeSnap.i,
                nativeQ: nativeSnap.q,
                nativeSampleRateHz: nativeSnap.rate
            )
            let frame = try engine.process(
                [:],
                count: 1024,
                settings: settings,
                externalEnvironmentIQ: chunk,
                measure: block % 4 == 0
            )
            XCTAssertTrue(frame.transmitSpectra.isEmpty, "Local TX spectra must be bypassed in external WebSDR environment")
            let rx0 = try XCTUnwrap(frame.receptions[rx0ID])
            let rx1 = try XCTUnwrap(frame.receptions[rx1ID])
            rx0Peak = max(rx0Peak, rx0.levelDB)
            rx1Peak = max(rx1Peak, rx1.levelDB)
            if let env = rx0.environment { measuredEnv = env }
        }
        XCTAssertGreaterThan(rx0Peak, -30, "RX1 at stream center must recover the +1 kHz USB tone")
        XCTAssertGreaterThan(rx1Peak, -30, "RX2 at +2 kHz offset must recover the +3 kHz tone from the same WebSDR environment")
        let env = try XCTUnwrap(measuredEnv)
        XCTAssertEqual(env.centerHz, 14_200_000, accuracy: 1)
        XCTAssertEqual(env.sampleRate, 12_000.0, accuracy: 1, "Panorama 1× window must match native WebSDR IQ window")

        // Verify continuous free zoom across the 12 kHz IQ window (1× = 12 kHz, 16× = 750 Hz)
        let zoomed16 = RadioPanoramaViewport.zoomAnchored(
            currentZoom: 1.0, currentPanHz: 0, factor: 20.0, anchorFraction: 0.5, fullSpanHz: env.sampleRate
        )
        XCTAssertEqual(zoomed16.zoom, 16.0, accuracy: 1e-6)
        XCTAssertEqual(env.sampleRate / zoomed16.zoom, 750.0, accuracy: 1e-3)
        let zoomedOut = RadioPanoramaViewport.zoomAnchored(
            currentZoom: 2.0, currentPanHz: 1000, factor: 0.1, anchorFraction: 0.5, fullSpanHz: env.sampleRate
        )
        XCTAssertEqual(zoomedOut.zoom, 1.0, accuracy: 1e-6)
        XCTAssertEqual(zoomedOut.panHz, 0.0, accuracy: 1e-6)
    }

    @MainActor func testHoldResetGateAndWholeEnvironmentModeSwitch() {
        // 1. Hold-to-reset gate rejects quick clicks and fires exactly once on full hold
        var gate = RadioHoldGate(duration: 0.75)
        gate.begin()
        XCTAssertFalse(gate.update(elapsed: 0.20))
        XCTAssertEqual(gate.progress, 0.20 / 0.75, accuracy: 1e-4)
        XCTAssertTrue(gate.end(), "Releasing early must report aborted hold without firing")

        gate.begin()
        XCTAssertFalse(gate.update(elapsed: 0.60))
        XCTAssertTrue(gate.update(elapsed: 0.75), "Reaching hold duration must fire confirmation")
        XCTAssertFalse(gate.update(elapsed: 0.90), "Must not double-fire while button remains held")
        XCTAssertFalse(gate.end(), "Releasing after confirmation must not report abort")

        // 2. Whole-environment toggle switches cleanly between Local RF and WebSDR
        let model = RadioSceneModel()
        XCTAssertEqual(model.environmentMode, .local)
        XCTAssertFalse(model.webSDR.isEnvironmentActive)

        model.toggleEnvironmentMode()
        XCTAssertEqual(model.environmentMode, .webSDR)
        XCTAssertTrue(model.webSDR.isEnvironmentActive)
        // Idle WebSDR environment still supplies silent external IQ so local TXs never leak
        let idleChunk = model.webSDR.pullEnvironmentIQ(rfCount: 16_384, fallbackCenterHz: 10_000_000)
        XCTAssertNotNil(idleChunk)
        XCTAssertEqual(idleChunk?.i.count, 16_384)

        model.toggleEnvironmentMode()
        XCTAssertEqual(model.environmentMode, .local)
        XCTAssertFalse(model.webSDR.isEnvironmentActive)
        XCTAssertNil(model.webSDR.pullEnvironmentIQ(rfCount: 16_384, fallbackCenterHz: 10_000_000))
    }

    @MainActor func testWebSDRWidebandWaterfallParserPeakFinderAndBandPresets() throws {
        // 1. KiwiSDR /W/F full-band 0–30 MHz frame (zoom = 0, x_bin_server = 0, 1024 bins)
        var wfFull = Data([0x57, 0x2F, 0x46, 0x00]) // "W/F\0"
        wfFull.append(contentsOf: [0, 0, 0, 0])     // x_bin_server = 0
        wfFull.append(contentsOf: [0, 0, 0, 0])     // zoom = 0, uncompressed
        wfFull.append(contentsOf: [7, 0, 0, 0])     // seq = 7
        var bins = [UInt8](repeating: 135, count: 1024) // -120 dBm floor -> -88 dB display
        // Inject two strong HF carriers: ~7.1 MHz and ~14.2 MHz
        bins[242] = 215 // ~7.10 MHz (-40 dBm -> -8 dB display)
        bins[485] = 225 // ~14.22 MHz (-30 dBm -> 0 dB display)
        wfFull.append(contentsOf: bins)

        let parsedFull = try XCTUnwrap(KiwiWaterfallFrameParser.parse(wfFull))
        XCTAssertEqual(parsedFull.zoom, 0)
        XCTAssertEqual(parsedFull.sequence, 7)
        XCTAssertEqual(parsedFull.spanHz, 30_000_000, accuracy: 1)
        XCTAssertEqual(parsedFull.centerHz, 15_000_000, accuracy: 1)
        XCTAssertEqual(parsedFull.powerDB.count, 1024)

        // Compressed W/F frame must be rejected safely
        var wfCompressed = wfFull
        wfCompressed[10] = 0x01 // bit 16 = 0x00010000
        XCTAssertNil(KiwiWaterfallFrameParser.parse(wfCompressed))

        // 2. Peak finder detects both carriers and steps forward/backward cleanly
        let spectrum = parsedFull.toSpectrum()
        let peaks = RadioSpectrumPeakFinder.peaks(in: spectrum)
        XCTAssertEqual(peaks.count, 2)
        XCTAssertEqual(peaks[0].frequencyHz, 7_104_492, accuracy: 50_000)
        XCTAssertEqual(peaks[1].frequencyHz, 14_223_632, accuracy: 50_000)

        let nextFrom5M = try XCTUnwrap(RadioSpectrumPeakFinder.stepPeak(in: spectrum, from: 5_000_000, direction: .next))
        XCTAssertEqual(nextFrom5M.frequencyHz, peaks[0].frequencyHz, accuracy: 1)
        let nextFrom10M = try XCTUnwrap(RadioSpectrumPeakFinder.stepPeak(in: spectrum, from: 10_000_000, direction: .next))
        XCTAssertEqual(nextFrom10M.frequencyHz, peaks[1].frequencyHz, accuracy: 1)
        let prevFrom10M = try XCTUnwrap(RadioSpectrumPeakFinder.stepPeak(in: spectrum, from: 10_000_000, direction: .previous))
        XCTAssertEqual(prevFrom10M.frequencyHz, peaks[0].frequencyHz, accuracy: 1)

        // 3. SpyServer UINT8_FFT wideband spectrum decoding
        let spyFFT = try XCTUnwrap(SpyServerProtocol.decodeUInt8FFT(body: Data(repeating: 128, count: 1024), centerHz: 145_000_000, spanHz: 2_500_000))
        XCTAssertEqual(spyFFT.sampleRate, 2_500_000, accuracy: 1)
        XCTAssertEqual(spyFFT.centerHz, 145_000_000, accuracy: 1)
        XCTAssertEqual(spyFFT.powerDB.count, 1024)

        // 4. Band presets and peak jump drive RadioSceneModel cleanly
        let model = RadioSceneModel()
        model.setEnvironmentMode(.webSDR)
        let preset20m = try XCTUnwrap(RadioWebSDRBandPreset.hfPresets.first { $0.id == "20m" })
        model.applyWebSDRBandPreset(preset20m)
        XCTAssertEqual(model.webSDR.environmentState.widebandZoom, preset20m.kiwiZoom)
        XCTAssertEqual(model.settings.receivers[0].tuningHz, preset20m.tuningHz, accuracy: 1)
        XCTAssertEqual(model.settings.receivers[0].mode, .usb)

        model.webSDR.widebandHistory.render(spectrum, time: 0.1)
        model.editRX(model.settings.receivers[0].id) { $0.tuningHz = 5_000_000 }
        let jumped = try XCTUnwrap(model.jumpToWebSDRPeak(direction: .next))
        XCTAssertEqual(jumped, peaks[0].frequencyHz, accuracy: 1)
        XCTAssertEqual(model.settings.receivers[0].tuningHz, peaks[0].frequencyHz, accuracy: 1)
    }

    @MainActor func testRadioSceneUndoRedoStackCoalescingAndModelIntegration() throws {
        // 1. Pure stack coalesces rapid drags within 0.65s into a single undo entry
        var stack = RadioSceneUndoStack(maxDepth: 50, coalesceWindow: 0.65)
        let s0 = RadioSceneSettings.defaultScene()
        var s1 = s0; s1.transmitters[0].powerDBm = 34
        var s2 = s0; s2.transmitters[0].powerDBm = 28
        var s3 = s0; s3.transmitters[0].powerDBm = 22
        let snap0 = RadioSceneSnapshot(settings: s0, soloedTX: [], monitor: .single(nil), environmentRX: nil, environmentFreeMode: false)
        let snap1 = RadioSceneSnapshot(settings: s1, soloedTX: [], monitor: .single(nil), environmentRX: nil, environmentFreeMode: false)
        let snap2 = RadioSceneSnapshot(settings: s2, soloedTX: [], monitor: .single(nil), environmentRX: nil, environmentFreeMode: false)
        let snap3 = RadioSceneSnapshot(settings: s3, soloedTX: [], monitor: .single(nil), environmentRX: nil, environmentFreeMode: false)

        stack.record(before: snap0, after: snap1, actionName: "TX 01", coalesceKey: "tx:0", timestamp: 10.0)
        stack.record(before: snap1, after: snap2, actionName: "TX 01", coalesceKey: "tx:0", timestamp: 10.1)
        stack.record(before: snap2, after: snap3, actionName: "TX 01", coalesceKey: "tx:0", timestamp: 10.2)
        XCTAssertEqual(stack.undoStack.count, 1, "Continuous drag must coalesce into a single undo step")

        let undone = try XCTUnwrap(stack.undo(current: snap3))
        XCTAssertEqual(undone.snapshot, snap0)
        XCTAssertTrue(stack.canRedo)
        let redone = try XCTUnwrap(stack.redo(current: snap0))
        XCTAssertEqual(redone.snapshot, snap3)
        XCTAssertFalse(stack.canRedo)

        // After coalesce window expires, a new edit starts a distinct undo step
        var s4 = s3; s4.transmitters[0].powerDBm = 16
        let snap4 = RadioSceneSnapshot(settings: s4, soloedTX: [], monitor: .single(nil), environmentRX: nil, environmentFreeMode: false)
        stack.record(before: snap3, after: snap4, actionName: "TX 01", coalesceKey: "tx:0", timestamp: 12.0)
        XCTAssertEqual(stack.undoStack.count, 2)

        // 2. End-to-end RadioSceneModel undo/redo across TX, interferers, RX, and solo
        let model = RadioSceneModel()
        XCTAssertFalse(model.undoState.canUndo)
        XCTAssertFalse(model.undoState.canRedo)

        let tx0 = model.settings.transmitters[0].id
        let origFreq = model.settings.transmitters[0].carrierHz
        model.editTX(tx0) { $0.carrierHz = 145_000_000 }
        XCTAssertTrue(model.undoState.canUndo)
        XCTAssertEqual(model.settings.transmitters[0].carrierHz, 145_000_000)

        let jam = try XCTUnwrap(model.addInterferer(kind: .sweepChirp, nearHz: 145_000_000))
        XCTAssertEqual(model.settings.interferers.count, 1)

        model.addRX()
        XCTAssertEqual(model.settings.receivers.count, 3)

        // Undo Add RX -> 2 RX
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.settings.receivers.count, 2)
        XCTAssertTrue(model.undoState.canRedo)

        // Undo Add Interferer -> 0 interferers
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.settings.interferers.count, 0)

        // Undo TX edit -> original frequency
        XCTAssertTrue(model.undo())
        XCTAssertEqual(model.settings.transmitters[0].carrierHz, origFreq)
        XCTAssertFalse(model.undoState.canUndo)

        // Redo all 3 steps cleanly
        XCTAssertTrue(model.redo())
        XCTAssertEqual(model.settings.transmitters[0].carrierHz, 145_000_000)
        XCTAssertTrue(model.redo())
        XCTAssertEqual(model.settings.interferers.first?.id, jam.id)
        XCTAssertTrue(model.redo())
        XCTAssertEqual(model.settings.receivers.count, 3)
        XCTAssertFalse(model.undoState.canRedo)
    }

    @MainActor func testWaterfallReprojectionPreservesHistoryAndSpeedControlsVerticalScale() throws {
        // 1. Reprojection shifts & rescales existing waterfall pixels without blanking on retune or zoom
        let history = TVSpectrumHistory(
            width: 128,
            height: 24,
            rowsPerSecond: 12,
            preserveOnRetune: true,
            fillScrollGaps: true
        )
        var bins = [Float](repeating: -95, count: 128)
        // Bright carrier peak at +25% of span (+12.5 kHz in 50 kHz span centered at 10.000 MHz -> 10.0125 MHz)
        bins[96] = -10
        let spec0 = TVSpectrum(sampleRate: 50_000, centerHz: 10_000_000, powerDB: bins)
        history.update(spec0, time: 1.0)
        history.update(spec0, time: 1.5) // scrolls 6 rows down

        // Instant retune to 10.0125 MHz -> peak must shift cleanly from col 96 to center col 64 (zero blanking!)
        history.reproject(centerHz: 10_012_500)
        XCTAssertEqual(history.spectrum?.centerHz ?? 0, 10_012_500, accuracy: 1)
        let shiftedTrace = history.trace
        XCTAssertEqual(shiftedTrace.count, 128)
        XCTAssertGreaterThan(shiftedTrace[64], -20, "Existing carrier peak must move to center instead of wiping black")

        // Instant zoom in (50 kHz -> 25 kHz centered at 10.0125 MHz) keeps peak centered at col 64
        history.reproject(centerHz: 10_012_500, sampleRate: 25_000)
        XCTAssertEqual(history.spectrum?.sampleRate ?? 0, 25_000, accuracy: 1)
        XCTAssertGreaterThan(history.trace[64], -20, "Zooming must rescale existing waterfall rather than wiping black")

        // High-speed scroll fills multi-row shift cleanly with no black zebra scanline gaps
        history.rowsPerSecond = 48
        history.update(TVSpectrum(sampleRate: 25_000, centerHz: 10_012_500, powerDB: bins), time: 1.6) // dt=0.1 -> ~4-5 rows
        let imgData = try XCTUnwrap(history.image?.dataProvider?.data) as Data
        XCTAssertEqual(imgData[128 * 4 + 3], 255, "High-speed scroll gap must be filled cleanly")

        // 2. RadioSceneModel waterfall speed propagates to all RX, Free Panorama & WebSDR wideband histories
        let model = RadioSceneModel()
        let prevSpeed = model.waterfallSpeed.speedMultiplier
        defer { model.setWaterfallSpeed(prevSpeed) }

        model.setWaterfallSpeed(25.0)
        XCTAssertEqual(model.waterfallSpeed.rowsPerSecond, 300.0, accuracy: 0.1)
        XCTAssertEqual(model.waterfallSpeed.visibleSeconds, 0.4, accuracy: 0.01)
        XCTAssertEqual(model.waterfallSpeed.timeSpanBadge, "−400 ms")
        let rx0 = model.settings.receivers[0].id
        XCTAssertEqual(model.rxDisplay(rx0).history.rowsPerSecond, 300.0, accuracy: 0.1)
        XCTAssertEqual(model.rxDisplay(rx0).environmentHistory.rowsPerSecond, 300.0, accuracy: 0.1)
        XCTAssertEqual(model.freePanoramaDisplay.history.rowsPerSecond, 300.0, accuracy: 0.1)
        XCTAssertEqual(model.webSDR.widebandHistory.rowsPerSecond, 300.0, accuracy: 0.1)

        model.setWaterfallSpeed(0.25)
        XCTAssertEqual(model.waterfallSpeed.visibleSeconds, 40.0, accuracy: 0.1)
        XCTAssertEqual(model.rxDisplay(rx0).history.rowsPerSecond, 3.0, accuracy: 0.1)
    }

    @MainActor func testLocalWidebandPanoramaSynthesisZoomAndPeakJump() throws {
        // 1. Viewport math spans continuously from 48 kHz (×16) -> 768 kHz (IQ) -> 2998.2 MHz (1.8–3000 MHz)
        let zoomedOut = RadioLocalWidebandViewport.zoomAnchored(
            currentCenterHz: 100_000_000,
            currentSpanHz: RadioLocalWidebandViewport.iqSpanHz,
            factor: 0.0001,
            anchorFraction: 0.5
        )
        XCTAssertEqual(zoomedOut.spanHz, RadioLocalWidebandViewport.fullBandSpanHz, accuracy: 1)
        XCTAssertEqual(zoomedOut.centerHz, (1_800_000 + 3_000_000_000) / 2.0, accuracy: 1)

        let zoomedIn = RadioLocalWidebandViewport.zoomAnchored(
            currentCenterHz: 145_000_000,
            currentSpanHz: 20_000_000,
            factor: 10_000,
            anchorFraction: 0.5
        )
        XCTAssertEqual(zoomedIn.spanHz, RadioLocalWidebandViewport.minSpanHz, accuracy: 1)

        // 2. Full 1.8–3000 MHz synthesis detects cross-band transmitters (50.1 MHz & 2412 MHz) simultaneously
        let model = RadioSceneModel()
        model.configure { s in
            for i in s.transmitters.indices { s.transmitters[i].enabled = false }
            s.transmitters[0].enabled = true
            s.transmitters[0].carrierHz = 50_100_000
            s.transmitters[0].powerDBm = 46
            s.transmitters[1].enabled = true
            s.transmitters[1].carrierHz = 2_412_000_000
            s.transmitters[1].powerDBm = 52
            s.ambientNoiseDBmPerHz = -179
            s.receivers[0].tuningHz = 100_000_000
        }
        model.setLocalWidebandWindow(
            active: true,
            centerHz: (1_800_000 + 3_000_000_000) / 2.0,
            spanHz: RadioLocalWidebandViewport.fullBandSpanHz
        )
        let spec = try XCTUnwrap(model.localWidebandHistory.spectrum)
        XCTAssertEqual(spec.sampleRate, RadioLocalWidebandViewport.fullBandSpanHz, accuracy: 1)
        let peaks = RadioSpectrumPeakFinder.peaks(in: spec, thresholdAboveFloorDB: 8.0)
        XCTAssertTrue(peaks.contains { abs($0.frequencyHz - 50_100_000) < 5_000_000 }, "Full-band local waterfall must show 50.1 MHz TX")
        XCTAssertTrue(peaks.contains { abs($0.frequencyHz - 2_412_000_000) < 5_000_000 }, "Full-band local waterfall must show 2412 MHz TX")

        // 3. Peak jump in local wideband moves RX1 across bands to 2412 MHz
        let jumped = try XCTUnwrap(model.jumpToLocalWidebandPeak(direction: .next))
        XCTAssertEqual(jumped, 2_412_000_000, accuracy: 5_000_000)
        XCTAssertEqual(model.settings.receivers[0].tuningHz, jumped, accuracy: 1)
    }

    @MainActor func testExpandedInterfererCatalogCustomizationDSPAndLegacyDecode() async throws {
        // 1. Every one of the 17 interferer waveforms validates, synthesizes finite RF energy in DSP,
        //    and synthesizes cleanly in the local wideband panorama.
        XCTAssertEqual(RadioInterfererKind.allCases.count, 17)
        for kind in RadioInterfererKind.allCases {
            var settings = RadioSceneSettings()
            var rx = RadioSceneRX()
            rx.tuningHz = 100_000_000
            settings.receivers = [rx]
            settings.ambientNoiseDBmPerHz = -194

            var jam = RadioSceneInterferer()
            jam.applyKindDefaults(kind, preservePower: false)
            jam.carrierHz = 100_000_000
            jam.powerDBm = 46
            jam.dutyCycle = max(0.35, jam.dutyCycle)
            jam.spectralTiltDB = -6
            jam.driftHz = max(jam.driftHz, 1_500)
            jam.amDepth = max(jam.amDepth, 0.35)
            jam.customName = "Test \(kind.shortCode)"
            settings.interferers = [jam]
            try settings.validate()

            let processor = RadioSceneProcessor(startSample: 0)
            var peakDB: Float = -140
            for _ in 0..<8 {
                let f = try await processor.process(settings: settings, clips: [:]).frame
                if let env = f.receptions[rx.id]?.environment {
                    XCTAssertFalse(env.powerDB.contains { !$0.isFinite }, "\(kind.rawValue) produced non-finite spectrum bins")
                    peakDB = max(peakDB, env.powerDB.max() ?? -140)
                }
            }
            XCTAssertGreaterThan(peakDB, -90, "\(kind.rawValue) must inject measurable RF energy into RX window")

            var wbPeakDB: Float = -140
            for step in 0..<10 {
                let t = 0.004 + Double(step) * 0.011
                let wb = RadioLocalWidebandSynthesizer.synthesize(
                    settings: settings,
                    soloedTX: [],
                    observer: .init(xKm: 0, yKm: 0, heightM: 20, gainDB: 30, antenna: .init()),
                    centerHz: 100_000_000,
                    spanHz: 2_000_000,
                    time: t
                )
                XCTAssertFalse(wb.powerDB.contains { !$0.isFinite }, "\(kind.rawValue) wideband bins must be finite")
                wbPeakDB = max(wbPeakDB, wb.powerDB.max() ?? -140)
            }
            XCTAssertGreaterThan(wbPeakDB, -95, "\(kind.rawValue) must appear in local wideband panorama")
        }

        // 2. Presets, duplication, custom fields, and undo/redo
        let model = RadioSceneModel()
        let preset = try XCTUnwrap(RadioInterfererPreset.catalog.first { $0.id == "microwave-245" })
        let created = try XCTUnwrap(model.addInterferer(preset: preset, useSuggestedFrequency: true))
        XCTAssertEqual(created.kind, .microwaveOven)
        XCTAssertEqual(created.carrierHz, 2_450_000_000, accuracy: 1)
        let dup = try XCTUnwrap(model.duplicateInterferer(created.id))
        XCTAssertEqual(model.settings.interferers.count, 2)
        XCTAssertNotEqual(dup.id, created.id)
        XCTAssertEqual(dup.kind, .microwaveOven)
        model.undo()
        XCTAssertEqual(model.settings.interferers.count, 1)

        // 3. Backward-compatible decoding of legacy interferer JSON (without new customization keys)
        let legacyJSON = """
        {
          "id": "11111111-2222-3333-4444-555555555555",
          "enabled": true,
          "kind": "Comb Spurs",
          "carrierHz": 145000000,
          "powerDB": -3,
          "bandwidthHz": 120000,
          "rateHz": 2.0,
          "positionKm": 1.0,
          "positionYKm": -0.5,
          "heightM": 30.0
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(RadioSceneInterferer.self, from: legacyJSON)
        XCTAssertEqual(decoded.kind, .combSpurs)
        XCTAssertEqual(decoded.lineCount, 7)
        XCTAssertEqual(decoded.dutyCycle, 0.25, accuracy: 1e-6)
        XCTAssertEqual(decoded.customName, "")
    }

    @MainActor func testSpecialTerrestrialTVTransmitterAndReceiverIntegration() async throws {
        // 1. Add TV broadcast pair, verify slot limits (max 2 TX / max 2 RX), undo/redo, and session persistence.
        let model = RadioSceneModel()
        model.configure { s in
            for i in s.transmitters.indices { s.transmitters[i].enabled = false }
            s.ambientNoiseDBmPerHz = -179
        }
        let pair = model.addTVPair(system: .palDK)
        let tvTX = try XCTUnwrap(pair.tx)
        let tvRX = try XCTUnwrap(pair.rx)
        XCTAssertEqual(model.settings.tvTransmitters.count, 1)
        XCTAssertEqual(model.settings.tvReceivers.count, 1)
        XCTAssertNotNil(model.addTVTX(system: .ntscM))
        XCTAssertNil(model.addTVTX(system: .palDK), "TV TX must cap at 2 slots")
        XCTAssertNotNil(model.addTVRX(system: .ntscM))
        XCTAssertNil(model.addTVRX(system: .palDK), "TV RX must cap at 2 slots")
        model.undo(); model.undo()
        XCTAssertEqual(model.settings.tvTransmitters.count, 1)
        XCTAssertEqual(model.settings.tvReceivers.count, 1)

        // 2. Link evaluator: clean link -> high C/N; adding in-channel jammer degrades C/N; off-channel -> no carrier.
        let cleanLink = RadioTVLinkEvaluator.evaluate(rx: tvRX, in: model.settings)
        XCTAssertEqual(cleanLink.matchedTXID, tvTX.id)
        XCTAssertGreaterThan(cleanLink.carrierToNoiseDB, 30)

        var jammed = model.settings
        var jam = RadioSceneInterferer()
        jam.applyKindDefaults(.bandNoise, preservePower: false)
        jam.carrierHz = tvTX.carrierHz + 1_000_000
        jam.powerDBm = 46
        jam.positionKm = 0.5
        jam.positionYKm = 0.0
        jammed.interferers = [jam]
        let jammedLink = RadioTVLinkEvaluator.evaluate(rx: tvRX, in: jammed)
        XCTAssertLessThan(jammedLink.carrierToNoiseDB, cleanLink.carrierToNoiseDB - 15,
                          "In-channel interferer must degrade TV C/N")

        var offChRX = tvRX
        offChRX.tuningHz = 620_000_000
        let snowLink = RadioTVLinkEvaluator.evaluate(rx: offChRX, in: model.settings)
        XCTAssertNil(snowLink.matchedTXID)
        XCTAssertEqual(snowLink.carrierToNoiseDB, 0, accuracy: 0.01)

        // 3. Full TVUnifiedChannelEngine decode using link settings produces valid 720x576 raster + locked sync + audio.
        var tvEngine = TVUnifiedChannelEngine(system: .palDK, seed: cleanLink.settings.seed)
        var lastRec: TerrestrialReception?
        for frameIdx in Int64(0)..<3 {
            let src = RadioTVFrameUtility.animatedTestCard(standard: .pal, frameIndex: frameIdx)
            let comp = try TVEngine.encode(src, frameIndex: frameIdx, execution: .accelerated, damage: cleanLink.settings.transmitter.encoder)
            let pcm = RadioTVFrameUtility.testTonePCM(frameIndex: frameIdx, standard: .pal, toneHz: tvTX.toneHz)
            lastRec = try tvEngine.process(comp, settings: cleanLink.settings, audio: pcm)
        }
        let rec = try XCTUnwrap(lastRec)
        XCTAssertEqual(rec.frame.standard, .pal)
        let cg = try XCTUnwrap(RadioTVFrameUtility.makeCGImage(from: rec.frame))
        XCTAssertEqual(cg.width, 720)
        XCTAssertEqual(cg.height, 576)
        XCTAssertGreaterThan(rec.recoveredLines, 450)
        XCTAssertFalse(rec.audio.isEmpty)

        // 3b. Real waveform-level co-channel injection: a CW interferer at f_V + 1.5 MHz
        //     produces measurable beat ripple on a flat color bar in the decoded TVFrame.
        var cwJamScene = model.settings
        var cwJam = RadioSceneInterferer()
        cwJam.applyKindDefaults(.cwTone, preservePower: false)
        cwJam.carrierHz = tvTX.carrierHz + 1_500_000
        cwJam.powerDBm = 40
        cwJam.positionKm = 1.0
        cwJam.positionYKm = 0.0
        cwJamScene.interferers = [cwJam]
        let waveformLink = RadioTVLinkEvaluator.evaluate(rx: tvRX, in: cwJamScene, includeCoChannelAsAWGN: false)
        let injector = RadioTVCoChannelInjector()
        var injectedCount = 0
        var jammedEngine = TVUnifiedChannelEngine(system: .palDK, seed: waveformLink.settings.seed)
        var beatRec: TerrestrialReception?
        for frameIdx in Int64(0)..<3 {
            let src = RadioTVFrameUtility.animatedTestCard(standard: .pal, frameIndex: frameIdx)
            let comp = try TVEngine.encode(src, frameIndex: frameIdx, execution: .accelerated, damage: waveformLink.settings.transmitter.encoder)
            let pcm = RadioTVFrameUtility.testTonePCM(frameIndex: frameIdx, standard: .pal, toneHz: tvTX.toneHz)
            beatRec = try jammedEngine.process(comp, settings: waveformLink.settings, audio: pcm) { ch in
                injectedCount = injector.inject(
                    into: &ch,
                    rx: tvRX,
                    matchedTXID: tvTX.id,
                    visionCarrierHz: tvTX.carrierHz,
                    scene: cwJamScene
                )
            }
        }
        XCTAssertEqual(injectedCount, 1)
        let beatFrame = try XCTUnwrap(beatRec?.frame)
        func barLumaStdDev(_ f: TVFrame) -> Float {
            // Sample the flat white bar (x = 15..75, row = 180)
            let rowStart = 180 * f.standard.width
            let lumas = (15..<75).map { x -> Float in
                let px = f.rgb[rowStart + x]
                return 0.299 * px.x + 0.587 * px.y + 0.114 * px.z
            }
            let mean = lumas.reduce(0, +) / Float(lumas.count)
            let variance = lumas.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(lumas.count)
            return sqrt(variance)
        }
        let cleanRipple = barLumaStdDev(rec.frame)
        let beatRipple = barLumaStdDev(beatFrame)
        XCTAssertGreaterThan(beatRipple, cleanRipple * 2.5 + 0.03,
                             "CW interferer injected into TVChannelIQ must create real beat stripes in decoded luma")

        // 4. Narrowband RX tuned to TV Vision Carrier & FM Sound Carrier both measure real RF energy in RadioSceneProcessor.
        var rfSettings = model.settings
        rfSettings.receivers[0].mode = .am
        rfSettings.receivers[0].tuningHz = tvTX.carrierHz
        rfSettings.receivers[1].mode = .wfm
        rfSettings.receivers[1].tuningHz = tvTX.soundCarrierHz
        let proc = RadioSceneProcessor(startSample: 0)
        var visionPeak: Float = -140
        var soundPeak: Float = -140
        for _ in 0..<4 {
            let f = try await proc.process(settings: rfSettings, clips: [:]).frame
            if let v = f.receptions[rfSettings.receivers[0].id]?.environment?.powerDB.max() { visionPeak = max(visionPeak, v) }
            if let s = f.receptions[rfSettings.receivers[1].id]?.environment?.powerDB.max() { soundPeak = max(soundPeak, s) }
        }
        XCTAssertGreaterThan(visionPeak, -50, "Narrowband RX must detect TV vision carrier")
        XCTAssertGreaterThan(soundPeak, -65, "Narrowband WFM RX must detect TV +6.5 MHz FM sound carrier")

        // 5. Wideband panorama synthesis renders both Vision (495.25 MHz) & Sound (501.75 MHz) peaks.
        let wb = RadioLocalWidebandSynthesizer.synthesize(
            settings: model.settings,
            soloedTX: [],
            observer: .init(xKm: 0, yKm: 0, heightM: 15, gainDB: 0, antenna: .init()),
            centerHz: 498_500_000,
            spanHz: 20_000_000,
            time: 0.1
        )
        let peaks = RadioSpectrumPeakFinder.peaks(in: wb, thresholdAboveFloorDB: 8.0)
        XCTAssertTrue(peaks.contains { abs($0.frequencyHz - tvTX.carrierHz) < 500_000 }, "Wideband must show TV vision carrier")
        XCTAssertTrue(peaks.contains { abs($0.frequencyHz - tvTX.soundCarrierHz) < 500_000 }, "Wideband must show TV FM sound carrier")

        // 6. Session persistence round-trip preserves tvTransmitters & tvReceivers.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("analine-tv-scene-\(UUID().uuidString).analine")
        defer { try? FileManager.default.removeItem(at: url) }
        try model.writeSession(to: url)
        let restored = RadioSceneModel()
        let doc = try RadioSessionDocument.read(from: url)
        try restored.restoreSession(doc, from: url)
        XCTAssertEqual(restored.settings.tvTransmitters, model.settings.tvTransmitters)
        XCTAssertEqual(restored.settings.tvReceivers, model.settings.tvReceivers)
    }
}
