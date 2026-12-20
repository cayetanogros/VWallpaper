import AVFoundation
import AppKit

/// Plays one muted, looping video and cross-fades to the next one.
/// No controls: it should look like a still wallpaper that happens to move.
final class VideoWallpaperView: NSView {
    static let fadeDuration: CFTimeInterval = 2

    private final class Clip {
        let url: URL
        let player = AVQueuePlayer()
        let looper: AVPlayerLooper
        let layer: AVPlayerLayer
        var naturalSize: CGSize?
        var readiness: NSKeyValueObservation?

        init(url: URL) {
            self.url = url
            player.isMuted = true
            player.volume = 0
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.allowsExternalPlayback = false
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            layer = AVPlayerLayer(player: player)
        }

        func stop() {
            readiness = nil
            looper.disableLooping()
            player.pause()
            player.removeAllItems()
            layer.removeFromSuperlayer()
        }
    }

    private var visible: Clip?
    /// The incoming clip, waiting for its first frame or fading in.
    private var pending: Clip?
    private var fit: FitMode = .fill
    private var paused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(url: URL, fit: FitMode, color: NSColor) {
        layer?.backgroundColor = color.cgColor
        self.fit = fit
        let target = pending ?? visible
        guard target?.url != url else { return layoutClips() }

        pending?.stop()
        let clip = Clip(url: url)
        pending = clip
        clip.layer.opacity = 0
        layer?.addSublayer(clip.layer)
        layoutClips()
        loadNaturalSize(of: clip)
        if !paused { clip.player.play() }
        // Fade in only once a frame is decoded, so the fade never starts from black.
        clip.readiness = clip.layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self, weak clip] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async {
                guard let self, let clip, clip.readiness != nil else { return }
                clip.readiness = nil
                self.fadeIn(clip)
            }
        }
    }

    func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        log.notice("Playback \(paused ? "paused" : "resumed", privacy: .public)")
        for clip in [visible, pending].compactMap({ $0 }) {
            paused ? clip.player.pause() : clip.player.play()
        }
    }

    func stop() {
        pending?.stop()
        visible?.stop()
        pending = nil
        visible = nil
    }

    override func layout() {
        super.layout()
        layoutClips()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutClips()
    }

    private func fadeIn(_ clip: Clip) {
        let outgoing = visible
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, pending === clip else { return }
            outgoing?.stop()
            visible = clip
            pending = nil
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Self.fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        clip.layer.opacity = 1
        clip.layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func layoutClips() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for clip in [visible, pending].compactMap({ $0 }) {
            clip.layer.frame = bounds
            switch fit {
            case .fill: clip.layer.videoGravity = .resizeAspectFill
            case .fit: clip.layer.videoGravity = .resizeAspect
            case .stretch: clip.layer.videoGravity = .resize
            case .center:
                clip.layer.videoGravity = .resizeAspect
                if let pixels = clip.naturalSize {
                    // Actual pixel size, like macOS's Center option for pictures.
                    let scale = window?.backingScaleFactor ?? 2
                    let size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
                    clip.layer.frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                              width: size.width, height: size.height)
                }
            }
        }
        CATransaction.commit()
    }

    private func loadNaturalSize(of clip: Clip) {
        Task { [weak self, weak clip] in
            guard let url = clip?.url,
                  let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
                  let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return }
            let rect = CGRect(origin: .zero, size: size).applying(transform)
            clip?.naturalSize = CGSize(width: abs(rect.width), height: abs(rect.height))
            self?.layoutClips()
        }
    }
}
