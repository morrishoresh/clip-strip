import AppKit
import SwiftUI

/// Borderless floating panel used for the tray instead of NSPopover, which closes itself
/// when other apps activate. This panel only closes when AppDelegate orders it out.
final class StripPanel: NSPanel {
    private weak var anchor: NSStatusBarButton?
    private var resizeObserver: NSObjectProtocol?
    private var mouseDown: NSEvent?
    /// Called once the pointer moves a few points after a mouse-down on a card.
    /// Returns true when it started a dragging session.
    var onCardDrag: ((CardAnchorView, NSEvent) -> Bool)?
    /// Called with the pasteboard of a drag dropped on the tray from another app. Returns true if it was recorded.
    var onDrop: ((NSPasteboard) -> Bool)? {
        get { dropView.onDrop }
        set { dropView.onDrop = newValue }
    }
    /// Called when a drag from another app enters or leaves the tray.
    var onDropTargeted: ((Bool) -> Void)? {
        get { dropView.onTargeted }
        set { dropView.onTargeted = newValue }
    }
    private var dropView: DropHostingView<AnyView> { contentView as! DropHostingView<AnyView> }

    init<Content: View>(rootView: Content, anchor: NSStatusBarButton) {
        self.anchor = anchor
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let content = rootView
            .background(GlassBackground(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        contentView = DropHostingView(rootView: AnyView(content))

        // The tray grows as items are added; keep the top edge pinned below the menu bar.
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: self, queue: .main) { [weak self] _ in
            self?.reposition()
        }
    }

    deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
    }

    override var canBecomeKey: Bool { true }

    /// Starts card drags here rather than with SwiftUI's .onDrag, which carries a single item.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDown = event
        case .leftMouseDragged:
            if let down = mouseDown, hypot(event.locationInWindow.x - down.locationInWindow.x,
                                           event.locationInWindow.y - down.locationInWindow.y) > 4 {
                mouseDown = nil
                if let card = contentView?.cardAnchor(at: down.locationInWindow), onCardDrag?(card, down) == true { return }
            }
        case .leftMouseUp:
            mouseDown = nil
        default:
            break
        }
        super.sendEvent(event)
    }

    func show() {
        setContentSize(contentView?.fittingSize ?? .zero)
        reposition()
        orderFrontRegardless()
    }

    /// Centers the panel under the status item, kept on screen.
    func reposition() {
        guard let button = anchor, let buttonWindow = button.window else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var origin = NSPoint(x: buttonFrame.midX - frame.width / 2, y: buttonFrame.minY - frame.height - 6)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - frame.width - 8)
        if frame.origin != origin { setFrameOrigin(origin) }
        invalidateShadow()
    }
}

/// Hosting view that accepts drags from other apps, so their content can be added to the tray.
private final class DropHostingView<Content: View>: NSHostingView<Content> {
    var onDrop: ((NSPasteboard) -> Bool)?
    var onTargeted: ((Bool) -> Void)?

    private static var acceptedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, .string, .rtf, .rtfd, .html, .tiff, .png, .pdf,
         NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")]
    }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes(Self.acceptedTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Cards dragged out of the tray itself have a source in this app; dropping them back is a no-op.
        guard sender.draggingSource == nil else { return [] }
        onTargeted?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource == nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onTargeted?(false) }

    override func draggingEnded(_ sender: NSDraggingInfo) { onTargeted?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        guard sender.draggingSource == nil else { return false }
        return onDrop?(sender.draggingPasteboard) ?? false
    }
}

/// The system glass material (macOS 26+), falling back to the popover material on older systems.
private struct GlassBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.style = .regular
            view.cornerRadius = cornerRadius
            return view
        }
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        // Panel is rarely key; keep the material from going flat when inactive.
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
