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
        model.editTX(tx0) { $0.powerDB = -6 }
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
            s.noiseDB = -62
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
}
