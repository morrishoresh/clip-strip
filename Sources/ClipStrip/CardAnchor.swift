import AppKit
import SwiftUI

/// Invisible AppKit view behind each card, so StripPanel can find the card under a mouse-down
/// and start a drag from it.
struct CardAnchor: NSViewRepresentable {
    let itemID: UUID

    func makeNSView(context: Context) -> CardAnchorView {
        let view = CardAnchorView()
        view.itemID = itemID
        return view
    }

    func updateNSView(_ view: CardAnchorView, context: Context) {
        view.itemID = itemID
    }
}

final class CardAnchorView: NSView {
    var itemID: UUID?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The card as drawn in the window, for the drag image.
    func snapshot() -> NSImage? {
        guard let host = window?.contentView else { return nil }
        let rect = convert(bounds, to: host)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        host.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
}

extension NSView {
    /// Visible card under a point in window coordinates. Cards the lazy grid created but scrolled
    /// out of view are skipped: those below the grid lie under the footer.
    func cardAnchor(at windowPoint: NSPoint) -> CardAnchorView? {
        cardAnchorViews().first { $0.visibleRect.contains($0.convert(windowPoint, from: nil)) }
    }

    /// Created cards by item ID.
    func cardAnchors() -> [UUID: CardAnchorView] {
        Dictionary(cardAnchorViews().compactMap { view in view.itemID.map { ($0, view) } }, uniquingKeysWith: { a, _ in a })
    }

    private func cardAnchorViews() -> [CardAnchorView] {
        subviews.flatMap { ($0 as? CardAnchorView).map { [$0] } ?? $0.cardAnchorViews() }
    }
}
