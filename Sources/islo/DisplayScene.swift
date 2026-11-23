import AppKit
import MetalKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// The wallpaper on one display: its own borderless window, view, renderer
/// and land. Main-thread only.
final class DisplayScene {
    let displayID: CGDirectDisplayID
    let window: NSWindow
    let view: MTKView
    let renderer: Renderer
    private let model: IslandModel
    private var screenFrame: CGRect

    init?(screen: NSScreen, resources: RenderResources, theme: Theme) {
        let model = IslandModel()
        guard let renderer = Renderer(resources: resources, model: model, theme: theme) else { return nil }
        self.model = model
        self.renderer = renderer
        displayID = screen.displayID
        screenFrame = screen.frame

        // A borderless, click-through window just above the system wallpaper
        // and below Finder's desktop icons.
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false

        view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: resources.device)
        view.preferredFramesPerSecond = 24
        view.colorPixelFormat = .bgra8Unorm
        view.delegate = renderer
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        window.orderFront(nil)
    }

    var isVisible: Bool { window.occlusionState.contains(.visible) }

    /// The display moved or changed resolution.
    func place(on screen: NSScreen) {
        guard screen.frame != screenFrame else { return }
        screenFrame = screen.frame
        window.setFrame(screen.frame, display: true)
    }

    /// Takes the icons that sit on this display. Finder gives every icon in
    /// one space, in points from the top-left corner of the main display
    /// with y going down; the scene wants points from its own top-left.
    func showIcons(_ finderPoints: [CGPoint], mainDisplayHeight: CGFloat) {
        let left = screenFrame.minX
        let top = mainDisplayHeight - screenFrame.maxY
        let bounds = CGRect(origin: .zero, size: screenFrame.size)
        let local = finderPoints
            .map { CGPoint(x: $0.x - left, y: $0.y - top) }
            .filter { bounds.contains($0) }
        model.setTargets(local)
    }

    func close() {
        view.isPaused = true
        view.delegate = nil
        window.orderOut(nil)
        window.close()
    }
}
