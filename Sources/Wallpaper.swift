import AppKit
import AVFoundation
import MetalKit

// MARK: - What can be shown

/// A built-in animated scene. The raw value is the name of its fragment function in Shaders.metal.
enum Scene: String, CaseIterable {
    case aurora, silk, deepSpace, horizon, snowfall

    var title: String {
        switch self {
        case .aurora: return "Aurora"
        case .silk: return "Silk"
        case .deepSpace: return "Deep Space"
        case .horizon: return "Horizon"
        case .snowfall: return "Snowfall"
        }
    }

    /// Share of the screen's full resolution to draw at. Soft scenes look the same at
    /// a lower resolution and use much less power.
    var resolution: CGFloat {
        switch self {
        case .aurora, .silk, .deepSpace: return 0.5
        case .snowfall: return 0.6
        case .horizon: return 0.75
        }
    }
}

enum Source: Equatable {
    case scene(Scene)
    case video(URL)

    /// The form kept in the app's preferences: `scene:aurora` or `video:/path/to/file.mp4`.
    var stored: String {
        switch self {
        case .scene(let scene): return "scene:" + scene.rawValue
        case .video(let url): return "video:" + url.path
        }
    }

    init?(stored: String) {
        if stored.hasPrefix("scene:"), let scene = Scene(rawValue: String(stored.dropFirst(6))) {
            self = .scene(scene)
        } else if stored.hasPrefix("video:") {
            self = .video(URL(fileURLWithPath: String(stored.dropFirst(6))))
        } else {
            return nil
        }
    }
}

// MARK: - Drawing scenes

struct WallpaperError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Compiles the shaders once and draws any scene into any target.
final class SceneRenderer {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let grid: MTLTexture
    private var pipelines: [Scene: MTLRenderPipelineState] = [:]

    private struct Uniforms {
        var size: SIMD2<Float>
        var time: Float
    }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw WallpaperError("This Mac has no graphics processor that supports Metal.")
        }
        guard let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal") else {
            throw WallpaperError("Shaders.metal is missing from the app. Build it again with build.sh.")
        }
        self.device = device
        self.queue = queue
        library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        grid = try Self.makeGrid(device)
    }

    /// Random values the shaders build clouds, hills and light from. Always the same, so scenes are too.
    private static func makeGrid(_ device: MTLDevice) throws -> MTLTexture {
        let side = 256
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: side, height: side, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw WallpaperError("Couldn't set up the graphics processor.")
        }
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let values = (0..<side * side).map { _ -> UInt8 in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return UInt8(truncatingIfNeeded: state >> 32)
        }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: values, bytesPerRow: side)
        return texture
    }

    func prepare(_ scene: Scene) throws {
        guard pipelines[scene] == nil else { return }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreen")
        descriptor.fragmentFunction = library.makeFunction(name: scene.rawValue)
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        pipelines[scene] = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    func draw(_ scene: Scene, time: Double, size: CGSize, pass: MTLRenderPassDescriptor, in buffer: MTLCommandBuffer) {
        guard let pipeline = pipelines[scene],
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = Uniforms(size: SIMD2(Float(size.width), Float(size.height)), time: Float(time))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(grid, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}

// MARK: - Views that fill a wallpaper window

protocol WallpaperView: NSView {
    var isPlaying: Bool { get set }
}

final class SceneView: MTKView, MTKViewDelegate, WallpaperView {
    private let scene: Scene
    private let renderer: SceneRenderer
    /// Scene time only advances while playing, so resuming never jumps.
    private var time = 40.0
    private var lastFrame: CFTimeInterval?

    init(scene: Scene, renderer: SceneRenderer, frameRate: Int) throws {
        self.scene = scene
        self.renderer = renderer
        try renderer.prepare(scene)
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = SceneRenderer.pixelFormat
        preferredFramesPerSecond = frameRate
        autoResizeDrawable = false
        isPaused = true
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    var isPlaying: Bool {
        get { !isPaused }
        set {
            guard newValue == isPaused else { return }
            lastFrame = nil
            isPaused = !newValue
        }
    }

    override func layout() {
        super.layout()
        let scale = (window?.backingScaleFactor ?? 2) * scene.resolution
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard size != drawableSize, size.width > 0, size.height > 0 else { return }
        drawableSize = size
        // Draw one frame even while paused, so the desktop is never blank.
        if isPaused { draw() }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        if let lastFrame { time += min(now - lastFrame, 0.1) }
        lastFrame = now
        // Shaders use 32-bit floats, which get too coarse for smooth motion after many hours.
        if time > 4 * 3600 { time = 40 }

        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = renderer.queue.makeCommandBuffer() else { return }
        renderer.draw(scene, time: time, size: drawableSize, pass: pass, in: buffer)
        buffer.present(drawable)
        buffer.commit()
    }
}

final class VideoView: NSView, WallpaperView {
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper

    init(url: URL, muted: Bool) {
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        super.init(frame: .zero)
        player.isMuted = muted
        player.preventsDisplaySleepDuringVideoPlayback = false
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = .black
        self.layer = layer
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var isPlaying = false {
        didSet {
            guard isPlaying != oldValue else { return }
            if isPlaying { player.play() } else { player.pause() }
        }
    }
}

// MARK: - Window

/// A window that covers one screen, above the system wallpaper and below the desktop icons.
final class WallpaperWindow: NSWindow {
    private let wallpaper: WallpaperView
    private var occlusionObserver: NSObjectProtocol?

    /// Whether the app wants playback. The window still pauses itself while nothing can see it.
    var wantsPlayback = false {
        didSet { updatePlayback() }
    }

    init(screen: NSScreen, view: WallpaperView) {
        wallpaper = view
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hasShadow = false
        animationBehavior = .none
        backgroundColor = .black
        contentView = view
        setFrame(screen.frame, display: true)

        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main
        ) { [weak self] _ in self?.updatePlayback() }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func updatePlayback() {
        wallpaper.isPlaying = wantsPlayback && occlusionState.contains(.visible)
    }

    func tearDown() {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        wallpaper.isPlaying = false
        close()
    }
}
