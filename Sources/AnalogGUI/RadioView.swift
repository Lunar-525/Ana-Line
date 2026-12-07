import SwiftUI
import AppKit
import AnalogCore

/// The Radio page is the shared environment only: sixteen fixed transmitters and
/// up to four receivers over summed complex RF. Stations go off air with their own
/// power switch, so the page never adds or removes transmitter slots.
@MainActor
struct RadioView: View {
    @ObservedObject var model: RadioSceneModel
    @State private var scrollProbe: Task<Void, Never>?

    var body: some View {
        GeometryReader { viewport in
            let minSceneHeight: CGFloat = model.settings.receivers.count == 3 ? 880 : 716
            let extra = max(0, viewport.size.height - 740)
            if viewport.size.height >= minSceneHeight {
                RadioSceneView(model: model, bottomHeight: 368 + extra)
                    .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
            } else {
                ScrollView {
                    RadioSceneView(model: model, bottomHeight: 368 + extra)
                        .padding(.bottom, 6)
                }
            }
        }
        .onAppear {
            if let count = ProcessInfo.processInfo.environment["ANALINE_RADIO_TX"].flatMap(Int.init) {
                let on = min(RadioSceneSettings.transmitterSlots, max(0, count))
                model.configure { settings in
                    for slot in settings.transmitters.indices { settings.transmitters[slot].enabled = slot < on }
                }
                model.muted = ProcessInfo.processInfo.environment["ANALINE_RADIO_MUTE"] != "0"
                model.play()
            }
            if ProcessInfo.processInfo.environment["ANALINE_SCROLL"] == "1", scrollProbe == nil,
               #available(macOS 14.0, *) {
                scrollProbe = Task { await RadioTrackpadProbe.run(model: model) }
            }
        }
        .onDisappear {
            scrollProbe?.cancel()
            model.pause()
        }
    }
}
