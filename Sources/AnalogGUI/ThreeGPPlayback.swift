import AVFoundation
import SwiftUI
import AnalogImaging

struct ThreeGPPlaybackMedia {
    enum File {
        case source(URL)
        case preview(ThreeGPDamageRenderer.Preview)
        case output(ThreeGPDamageRenderer.Output)
    }

    let file: File
    let range: Range<Double>

    var url: URL {
        switch file {
        case .source(let url): url
        case .preview(let preview): preview.url
        case .output(let output): output.playbackURL
        }
    }

    func localTime(at position: Double) -> CMTime {
        CMTime(seconds: max(0, min(position, range.upperBound - 0.001) - range.lowerBound),
               preferredTimescale: 60000)
    }
}

/// Prepares local files on a second player while the currently displayed file
/// continues running. Both players use the same source timeline.
@MainActor
final class ThreeGPPlayback: ObservableObject {
    let players = [AVPlayer(), AVPlayer()]
    @Published private(set) var visibleSlot = 0
    @Published private(set) var position = 0.0
    @Published private(set) var playing = false
    @Published var buffered: [Range<Double>] = []

    var onTime: (() -> Void)?
    var onEnd: ((Double) -> Void)?
    var onFailure: ((URL) -> Void)?
    var player: AVPlayer { players[visibleSlot] }
    var isSeeking: Bool { requestedPosition != nil }

    private var mediaBySlot: [ThreeGPPlaybackMedia?] = [nil, nil]
    private var pendingURL: URL?
    private var requestedPosition: Double?
    private var scrubbing = false
    private var transition: Task<Void, Never>?
    private var warmup: Task<Void, Never>?
    private var warmedURL: URL?
    private var warmedPosition: Double?
    private var clock: Task<Void, Never>?

    init() {
        for player in players {
            player.actionAtItemEnd = .pause
            player.volume = 0.85
        }
    }

    deinit {
        clock?.cancel()
        transition?.cancel()
        warmup?.cancel()
    }

    func begin() {
        guard clock == nil else { return }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled, let self else { return }
                tick()
            }
        }
    }

    func stop() {
        clock?.cancel()
        clock = nil
        cancelTransition()
        cancelWarmup()
        requestedPosition = nil
        scrubbing = false
        setPlaying(false)
    }

    func reset() {
        stop()
        for player in players { player.replaceCurrentItem(with: nil) }
        mediaBySlot = [nil, nil]
        position = 0
        buffered = []
    }

    func setMuted(_ muted: Bool) {
        for player in players { player.isMuted = muted }
    }

    func setPlaying(_ playing: Bool) {
        self.playing = playing
        applyRate()
    }

    func beginScrubbing() {
        scrubbing = true
        applyRate()
    }

    func endScrubbing() {
        scrubbing = false
        applyRate()
    }

    func present(_ media: ThreeGPPlaybackMedia, at target: Double? = nil) {
        let currentMedia = mediaBySlot[visibleSlot]
        let sameFile = currentMedia?.url == media.url
        if target == nil {
            if requestedPosition != nil || pendingURL == media.url { return }
            if sameFile {
                if let pendingURL, pendingURL != media.url { cancelTransition() }
                return
            }
        }
        cancelTransition()
        let position = target ?? livePosition
        guard media.range.contains(position) else { return }
        let prewarmed = media.url == warmedURL && warmedPosition.map { abs($0 - position) < 0.015 } == true
        cancelWarmup()
        if let target {
            requestedPosition = target
            self.position = target
            player.pause()
        }
        let slot = sameFile || currentMedia == nil ? visibleSlot : 1 - visibleSlot
        let destination = players[slot]
        if mediaBySlot[slot]?.url != media.url { install(media, on: slot) }
        if prewarmed, slot != visibleSlot, destination.currentItem?.status == .readyToPlay {
            commit(slot: slot, position: position)
            return
        }
        pendingURL = media.url
        transition = Task { [weak self] in
            guard let self else { return }
            let time = media.localTime(at: position)
            let ready = await destination.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            guard ready, destination.currentItem?.status != .failed else {
                let failedPosition = requestedPosition
                clearTransition()
                if let failedPosition { self.position = failedPosition }
                applyRate()
                onFailure?(media.url)
                return
            }
            var finalPosition = position
            if target == nil, slot != visibleSlot {
                let live = livePosition
                guard media.range.contains(live) else {
                    clearTransition()
                    return
                }
                if abs(live - position) > 0.04 {
                    finalPosition = live
                    let adjusted = await destination.seek(to: media.localTime(at: live),
                                                          toleranceBefore: .zero, toleranceAfter: .zero)
                    guard !Task.isCancelled else { return }
                    guard adjusted, media.range.contains(livePosition) else {
                        clearTransition()
                        return
                    }
                }
            }
            commit(slot: slot, position: finalPosition)
        }
    }

    func warmNextSegment(using mediaAt: (Double) -> ThreeGPPlaybackMedia?) {
        guard transition == nil, let current = mediaBySlot[visibleSlot], case .preview = current.file,
              current.range.upperBound - position <= 0.8 else { return }
        let boundary = current.range.upperBound
        guard let next = mediaAt(boundary), next.url != current.url,
              next.url != warmedURL else { return }
        cancelWarmup()
        let slot = 1 - visibleSlot
        let standby = players[slot]
        if mediaBySlot[slot]?.url != next.url { install(next, on: slot) }
        warmedURL = next.url
        warmup = Task { [weak self] in
            let ready = await standby.seek(to: next.localTime(at: boundary), toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled, let self else { return }
            warmup = nil
            if ready { warmedPosition = boundary }
        }
    }

    private func install(_ media: ThreeGPPlaybackMedia, on slot: Int) {
        let item = AVPlayerItem(url: media.url)
        if case .preview = media.file {
            item.forwardPlaybackEndTime = CMTime(seconds: media.range.upperBound - media.range.lowerBound,
                                                 preferredTimescale: 60000)
        }
        players[slot].replaceCurrentItem(with: item)
        mediaBySlot[slot] = media
    }

    private func commit(slot: Int, position: Double) {
        if slot != visibleSlot {
            player.pause()
            visibleSlot = slot
        }
        self.position = position
        clearTransition()
        applyRate()
        onTime?()
    }

    private var livePosition: Double {
        guard requestedPosition == nil, let media = mediaBySlot[visibleSlot] else { return position }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return position }
        return min(media.range.upperBound, max(media.range.lowerBound, media.range.lowerBound + seconds))
    }

    private func tick() {
        guard playing, !scrubbing, requestedPosition == nil,
              let media = mediaBySlot[visibleSlot], let item = player.currentItem,
              item.status == .readyToPlay else { return }
        let live = livePosition
        let duration = item.duration.seconds
        let end = duration.isFinite && duration > 0
            ? min(media.range.upperBound, media.range.lowerBound + duration) : media.range.upperBound
        if live >= end - 0.015, player.timeControlStatus == .paused {
            onEnd?(media.range.upperBound)
        } else if live != position {
            position = live
            onTime?()
        }
    }

    private func applyRate() {
        if playing, !scrubbing, requestedPosition == nil, player.currentItem != nil {
            player.play()
        } else {
            player.pause()
        }
    }

    private func cancelTransition() {
        transition?.cancel()
        if transition != nil {
            for player in players { player.currentItem?.cancelPendingSeeks() }
        }
        clearTransition()
    }

    private func clearTransition() {
        transition = nil
        pendingURL = nil
        requestedPosition = nil
    }

    private func cancelWarmup() {
        if let warmup {
            warmup.cancel()
            players[1 - visibleSlot].currentItem?.cancelPendingSeeks()
        }
        warmup = nil
        warmedURL = nil
        warmedPosition = nil
    }
}
