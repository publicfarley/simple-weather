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
    /// Called once, when there is a picture to show.
    let onFirstFrame: () -> Void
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
        let isChanged = context.coordinator.update(to: self)
        view.isPaused = playback != .animated
        view.enableSetNeedsDisplay = playback == .still
        // A still is costly, so it is drawn again only when it would look different.
        if playback == .still, isChanged { view.setNeedsDisplay() }
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        private var shown: MetalBackgroundView
        private var clock = SceneClock()
        private var lastFrame: ContinuousClock.Instant?
        private var hasDrawn = false

        init(_ view: MetalBackgroundView) { shown = view }

        /// Returns whether the picture changes.
        func update(to new: MetalBackgroundView) -> Bool {
            defer { shown = new }
            return !hasDrawn || new.values != shown.values || new.style != shown.style || new.playback != shown.playback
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
                if !hasDrawn {
                    hasDrawn = true
                    Task {
                        await shown.renderer.finish()
                        shown.onFirstFrame()
                    }
                }
            } catch {
                view.isPaused = true
                shown.onFailure(error)
            }
        }
    }
}
