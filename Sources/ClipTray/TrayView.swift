import AppKit
import ServiceManagement
import SwiftUI

// View state uses ObservableObjects: @State is a macro whose plugin ships only with Xcode,
// not the Command Line Tools that build.sh uses.

/// Selected card: follows the pointer, or the arrow keys via AppDelegate's key monitor.
final class TraySelection: ObservableObject {
    @Published var index = 0
    /// Bumped on keyboard moves only, so those scroll the tray to the selection but pointer moves don't.
    @Published private(set) var keyboardMoves = 0

    func moveByKeyboard(to index: Int) {
        self.index = index
        keyboardMoves += 1
    }

    /// Cards marked with ⌘-click / ⇧-click / a selection rectangle (⌘-drag), in the order they were marked; dragging a marked card
    /// drags all of them in that order.
    @Published var marked: [UUID] = []
    /// Last ⌘-clicked card, where a ⇧-click range starts.
    private var rangeStart: UUID?

    func toggleMark(_ id: UUID) {
        if let i = marked.firstIndex(of: id) { marked.remove(at: i) } else { marked.append(id) }
        rangeStart = id
    }

    func markRange(to id: UUID, in ids: [UUID]) {
        guard let end = ids.firstIndex(of: id) else { return }
        let start = rangeStart.flatMap { ids.firstIndex(of: $0) } ?? end
        // Walks from the range start toward the clicked card, so the marking order follows the click direction.
        let range = start <= end ? Array(ids[start...end]) : Array(ids[end...start].reversed())
        marked.append(contentsOf: range.filter { !marked.contains($0) })
        rangeStart = rangeStart ?? id
    }

    /// Marks kept while a selection rectangle is dragged.
    private var bandBase: [UUID] = []

    func beginBand() {
        bandBase = marked
    }

    /// `ids` in grid order.
    func updateBand(_ ids: [UUID]) {
        marked = bandBase + ids.filter { !bandBase.contains($0) }
        if let last = ids.last { rangeStart = last }
    }

    /// A drag from another app is over the tray.
    @Published var dropTargeted = false

    /// All marked items, in marking order, if `item` is marked; otherwise only `item`. Used for drag, paste and copy.
    func group(for item: ClipItem, in items: [ClipItem]) -> [ClipItem] {
        marked.contains(item.id)
            ? marked.compactMap { id in items.first { $0.id == id } }
            : [item]
    }

    func clearMarks() {
        cancelPendingClear()
        marked = []
        rangeStart = nil
    }

    /// Clear after a plain click on a marked card, held back for the double-click interval so a double-click
    /// on that card still pastes the whole group.
    private var pendingClear: DispatchWorkItem?

    func clearMarksUnlessDoubleClicked() {
        cancelPendingClear()
        let work = DispatchWorkItem { [weak self] in self?.clearMarks() }
        pendingClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    func cancelPendingClear() {
        pendingClear?.cancel()
        pendingClear = nil
    }

    func reset() {
        cancelPendingClear()
        dropTargeted = false
        index = 0
        marked = []
        rangeStart = nil
        bandBase = []
    }
}

private final class FooterState: ObservableObject {
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
}


/// Grid of recent clipboard items, newest first, scrolling vertically.
struct TrayView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var selection: TraySelection
    let onPaste: (ClipItem) -> Void

    @StateObject private var footer = FooterState()
    @StateObject private var scroller = TrayScroller()

    static let cardWidth: CGFloat = 150
    static let cardHeight: CGFloat = 156
    static let columns = 4
    private static let spacing: CGFloat = 10
    private static let padding: CGFloat = 12
    private static let visibleRows = 3
    /// Pointer within this distance of the top or bottom of the grid scrolls it, faster nearer the edge.
    private static let edgeZone: CGFloat = 50
    private static let maxScrollSpeed: CGFloat = 900

    var body: some View {
        VStack(spacing: 0) {
            if store.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("Copy or drop something and it will appear here")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 170)
            } else {
                GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.fixed(Self.cardWidth), spacing: Self.spacing), count: Self.columns),
                            spacing: Self.spacing
                        ) {
                            ForEach(Array(store.items.enumerated()), id: \.element.id) { index, item in
                                ClipCard(
                                    item: item,
                                    selected: index == selection.index,
                                    markNumber: selection.marked.firstIndex(of: item.id).map { $0 + 1 },
                                    onDelete: { delete(item) }
                                )
                                    .id(item.id)
                                    .background(CardAnchor(itemID: item.id))
                                    .onTapGesture { tapped(item) }
                                    .contextMenu {
                                        Button("Paste") { onPaste(item) }
                                        Button("Copy") { store.copy(selection.group(for: item, in: store.items)) }
                                        Divider()
                                        Button("Delete") { delete(item) }
                                    }
                            }
                        }
                        .padding(Self.padding)
                        .background(EnclosingScrollViewFinder { scroller.scrollView = $0 })
                    }
                    // Hover is tracked for the whole grid, not per card: when the grid scrolls under a resting
                    // pointer, per-card hover would not update.
                    .background(PointerTracker { point in
                        scroller.pointerY = point?.y
                        pointerMoved(height: geo.size.height)
                    })
                    .onAppear { scroller.onScroll = { pointerMoved(height: geo.size.height, scrolling: true) } }
                    .onDisappear { scroller.setSpeed(0) }
                    .onChange(of: selection.keyboardMoves) { _ in
                        guard store.items.indices.contains(selection.index) else { return }
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(store.items[selection.index].id) }
                    }
                }
                }
                .frame(height: gridHeight)
            }

            Divider()

            HStack {
                Toggle("Launch at Login", isOn: $footer.launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: footer.launchAtLogin, perform: setLaunchAtLogin)
                Spacer()
                if !store.items.isEmpty {
                    Text(selection.marked.isEmpty ? "⌘-click or ⌘-drag selects · double-click pastes" : "\(selection.marked.count) selected · drag to an app")
                        .foregroundStyle(.tertiary)
                    if !selection.marked.isEmpty {
                        Button("Clear Selection") { selection.clearMarks() }
                    }
                    Button("Clear") { store.clear() }
                }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: width)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: selection.dropTargeted ? 3 : 0)
        )
    }

    /// Selects the card under the pointer and sets the edge-scrolling speed.
    /// Between cards the selection stays where it was.
    private func pointerMoved(height: CGFloat, scrolling: Bool = false) {
        guard let y = scroller.pointerY, !store.items.isEmpty else {
            scroller.setSpeed(0)
            return
        }
        if let id = scroller.cardUnderPointer(), let index = store.items.firstIndex(where: { $0.id == id }),
           selection.index != index {
            selection.index = index
        }
        guard !scrolling else { return }
        let zone = Self.edgeZone
        let top = max(0, (zone - y) / zone), bottom = max(0, (y - (height - zone)) / zone)
        scroller.setSpeed(Self.maxScrollSpeed * (bottom * bottom - top * top))
    }

    /// ⌘-click toggles a card's mark, ⇧-click marks a range, a plain click clears the marks. A double-click pastes, via TrayPanel.
    private func tapped(_ item: ClipItem) {
        if let event = NSApp.currentEvent, (event.window as? TrayPanel)?.endedBand(event) == true { return }
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            selection.toggleMark(item.id)
        } else if flags.contains(.shift) {
            selection.markRange(to: item.id, in: store.items.map(\.id))
        } else if selection.marked.contains(item.id) {
            selection.clearMarksUnlessDoubleClicked()
        } else {
            selection.clearMarks()
        }
    }

    private func delete(_ item: ClipItem) {
        selection.marked.removeAll { $0 == item.id }
        store.remove(item)
        selection.index = min(selection.index, max(store.items.count - 1, 0))
    }

    private var width: CGFloat {
        let columns = CGFloat(Self.columns)
        return columns * Self.cardWidth + (columns - 1) * Self.spacing + 2 * Self.padding
    }

    /// Grows with the item count up to `visibleRows` rows, then scrolls.
    private var gridHeight: CGFloat {
        let rows = CGFloat(min((store.items.count + Self.columns - 1) / Self.columns, Self.visibleRows))
        return rows * Self.cardHeight + (rows - 1) * Self.spacing + 2 * Self.padding
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            NSAlert(error: error).runModal()
        }
        let actual = service.status == .enabled
        if footer.launchAtLogin != actual { footer.launchAtLogin = actual }
    }
}

private struct ClipCard: View {
    @ObservedObject var item: ClipItem
    let selected: Bool
    /// Position in the marking order, if marked.
    let markNumber: Int?
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if let icon = item.sourceIcon {
                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                }
                Text(item.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            // Keeps the title clear of the delete button.
            .padding(.trailing, 12)
            preview
                .frame(width: TrayView.cardWidth - 16, height: 96)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 4) {
                Text(item.detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let markNumber {
                    Text("\(markNumber)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(Color.accentColor))
                }
            }
        }
        .padding(8)
        .frame(width: TrayView.cardWidth, height: TrayView.cardHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(markNumber != nil ? Color.accentColor.opacity(0.25) : Color.primary.opacity(selected ? 0.12 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0)
        )
        .overlay(alignment: .topTrailing) {
            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Delete")
            .padding(5)
        }
        .contentShape(Rectangle())
        .help(item.sourceName.map { "Copied from \($0)" } ?? "")
    }

    @ViewBuilder private var preview: some View {
        if let thumbnail = item.thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(4)
        } else if let text = item.text {
            Text(String(text.prefix(300)))
                .font(.system(size: 10))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(6)
        } else {
            Image(systemName: "questionmark.square.dashed")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
        }
    }
}

/// Scrolls the grid's underlying NSScrollView continuously while the pointer rests near the top or bottom.
/// Ported from folio's Filmstrip.
private final class TrayScroller: ObservableObject {
    weak var scrollView: NSScrollView?
    var onScroll: (() -> Void)?
    /// Pointer y in the grid's visible area, from its top, while over it.
    var pointerY: CGFloat?
    private var speed: CGFloat = 0
    private var timer: Timer?
    private var last = Date()

    /// Item ID of the card under the mouse pointer.
    func cardUnderPointer() -> UUID? {
        guard let window = scrollView?.window else { return nil }
        let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return window.contentView?.cardAnchor(at: point)?.itemID
    }

    /// Points per second; positive scrolls toward older items, negative toward newer, 0 stops.
    func setSpeed(_ speed: CGFloat) {
        self.speed = speed
        if speed == 0 {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        last = Date()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        let now = Date()
        let dt = now.timeIntervalSince(last)
        last = now
        if scrollView?.scrollVertically(by: speed * dt) == true { onScroll?() }
    }
}

extension NSScrollView {
    /// Positive scrolls toward the bottom, negative toward the top. Returns false if already at that end.
    func scrollVertically(by points: CGFloat) -> Bool {
        guard let document = documentView else { return false }
        let clip = contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        var origin = clip.bounds.origin
        // In an unflipped document view, y grows upward, so scrolling down lowers the origin.
        let y = min(max(0, origin.y + points * (document.isFlipped ? 1 : -1)), maxY)
        guard y != origin.y else { return false }
        origin.y = y
        clip.scroll(to: origin)
        reflectScrolledClipView(clip)
        return true
    }
}

/// Reports the pointer location over the view, from its top left, or nil once the pointer leaves.
/// Used instead of .onContinuousHover, which never fires in the non-activating tray panel.
private struct PointerTracker: NSViewRepresentable {
    let moved: (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackerView {
        let view = TrackerView()
        view.moved = moved
        return view
    }

    func updateNSView(_ view: TrackerView, context: Context) {
        view.moved = moved
    }

    final class TrackerView: NSView {
        var moved: ((CGPoint?) -> Void)?

        override var isFlipped: Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        override func mouseEntered(with event: NSEvent) { moved?(convert(event.locationInWindow, from: nil)) }
        override func mouseMoved(with event: NSEvent) { moved?(convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { moved?(nil) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Hands over the AppKit scroll view that backs the SwiftUI ScrollView this is placed in.
private struct EnclosingScrollViewFinder: NSViewRepresentable {
    let found: (NSScrollView) -> Void

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {
        view.found = found
        view.report()
    }

    final class FinderView: NSView {
        var found: ((NSScrollView) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }
        func report() {
            if let scrollView = enclosingScrollView { found?(scrollView) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
