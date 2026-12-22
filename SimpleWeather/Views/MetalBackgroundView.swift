import MetalKit
import SwiftUI
import WeatherCore

/// Hosts the Metal background. SwiftUI has no view of its own for a renderer with several passes,
/// so this is the app's one UIKit wrapper; keep everything else in SwiftUI.
struct MetalBackgroundView: UIViewRepresentable {
    let renderer: BackgroundRenderer
    let values: SceneValues
    let style: BackgroundStyle
    let playback: BackgroundPlayback
    /// Called once if drawing fails; nothing more is drawn.
    let onFailure: (any Error) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = BackgroundRenderer.pixelFormat
        view.preferredFramesPerSecond = 30
        view.isUserInteractionEnabled = false
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.update(to: self)
        view.isPaused = playback != .animated
        view.enableSetNeedsDisplay = playback == .still
        if playback == .still { view.setNeedsDisplay() }
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        private var shown: MetalBackgroundView
        private var clock = SceneClock()
        private var lastFrame: ContinuousClock.Instant?

        init(_ view: MetalBackgroundView) { shown = view }

        func update(to new: MetalBackgroundView) {
            if new.values.needsNewClouds(after: shown.values) { new.renderer.restartClouds() }
            shown = new
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            if shown.playback == .still { view.setNeedsDisplay() }
        }

        func draw(in view: MTKView) {
            guard shown.playback != .paused, let drawable = view.currentDrawable else { return }
            do {
                if shown.playback == .still {
                    try shown.renderer.drawStill(shown.values, clock: clock, style: shown.style, into: drawable.texture, present: drawable)
                } else {
                    let now = ContinuousClock.now
                    let elapsed = lastFrame.map { (now - $0) / .seconds(1) } ?? 0
                    lastFrame = now
                    clock.advance(by: elapsed, windSpeed: shown.values.weather.windSpeed)
                    try shown.renderer.draw(shown.values, clock: clock, style: shown.style, into: drawable.texture, present: drawable)
                }
            } catch {
                view.isPaused = true
                shown.onFailure(error)
            }
        }
    }
}
