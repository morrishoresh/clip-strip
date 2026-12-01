import AppKit
import ServiceManagement
import SwiftUI

// View state uses ObservableObjects: @State is a macro whose plugin ships only with Xcode,
// not the Command Line Tools that build.sh uses.

/// Selected card: follows the pointer, or the arrow keys via AppDelegate's key monitor.
final class StripSelection: ObservableObject {
    @Published var index = 0
    /// Bumped on keyboard moves only, so those scroll the tray to the selection but pointer moves don't.
    @Published private(set) var keyboardMoves = 0

    func moveByKeyboard(to index: Int) {
        self.index = index
        keyboardMoves += 1
    }

    /// Cards marked with ⌘-click / ⇧-click, in the order they were marked; dragging a marked card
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

    /// A drag from another app is over the tray.
    @Published var dropTargeted = false

    func reset() {
        dropTargeted = false
        index = 0
        marked = []
        rangeStart = nil
    }
}

private final class FooterState: ObservableObject {
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
}


/// Grid of recent clipboard items, newest first, scrolling vertically.
struct StripView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var selection: StripSelection
    let onPaste: (ClipItem) -> Void

    @StateObject private var footer = FooterState()
    @StateObject private var scroller = StripScroller()

    static let cardWidth: CGFloat = 150
    static let cardHeight: CGFloat = 156
    static let columns = 4
    static let spacing: CGFloat = 10
    static let padding: CGFloat = 12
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
                                        Button("Copy") { store.copy(item) }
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
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { scroller.pointerY = point.y } else { scroller.pointerY = nil }
                        pointerMoved(height: geo.size.height)
                    }
                    .onAppear {
                        scroller.onScroll = { pointerMoved(height: geo.size.height, scrolling: true) }
                        scroller.itemCount = store.items.count
                    }
                    .onChange(of: store.items.count) { scroller.itemCount = $0 }
                    .onDisappear { scroller.setSpeed(0) }
                    .onChange(of: selection.keyboardMoves) { _ in
                        guard store.items.indices.contains(selection.index) else { return }
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(store.items[selection.index].id) }
                    }
                }
                }
                .frame(height: gridHeight)
                .overlay(alignment: .bottom) { moreBelowIndicator }
            }

            Divider()

            HStack {
                Toggle("Launch at Login", isOn: $footer.launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: footer.launchAtLogin, perform: setLaunchAtLogin)
                Spacer()
                if !store.items.isEmpty {
                    Text(selection.marked.isEmpty ? "⌘-click selects · arrows · Return" : "\(selection.marked.count) selected · drag to an app")
                        .foregroundStyle(.tertiary)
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

    /// Fade and "N more" button along the bottom edge while items are hidden below; the button scrolls down a page.
    @ViewBuilder private var moreBelowIndicator: some View {
        if scroller.hiddenBelow > 0 {
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [.clear, Color(nsColor: .windowBackgroundColor).opacity(0.5)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
                    .allowsHitTesting(false)
                Button(action: scroller.scrollPageDown) {
                    HStack(spacing: 3) {
                        Text("\(scroller.hiddenBelow) more")
                        Image(systemName: "chevron.down")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.regularMaterial))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 4)
            }
        }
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

    /// ⌘-click toggles a card's mark, ⇧-click marks a range, a plain click pastes.
    private func tapped(_ item: ClipItem) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            selection.toggleMark(item.id)
        } else if flags.contains(.shift) {
            selection.markRange(to: item.id, in: store.items.map(\.id))
        } else {
            onPaste(item)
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
                .frame(width: StripView.cardWidth - 16, height: 96)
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
        .frame(width: StripView.cardWidth, height: StripView.cardHeight, alignment: .top)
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
private final class StripScroller: ObservableObject {
    weak var scrollView: NSScrollView? {
        didSet {
            guard scrollView !== oldValue else { return }
            observeScrolling()
        }
    }
    /// Items in rows that are not fully visible below the visible area.
    @Published private(set) var hiddenBelow = 0
    /// Item count, for `hiddenBelow`; set by the view.
    var itemCount = 0 {
        didSet { updateHiddenBelow() }
    }
    private var observers: [NSObjectProtocol] = []
    var onScroll: (() -> Void)?
    /// Pointer y in the grid's visible area, from its top, while over it.
    var pointerY: CGFloat?
    private var speed: CGFloat = 0
    private var timer: Timer?
    private var last = Date()

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Recomputes `hiddenBelow` when the grid scrolls or its content resizes.
    private func observeScrolling() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let scrollView else { return }
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            self?.updateHiddenBelow()
        })
        if let document = scrollView.documentView {
            document.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in
                self?.updateHiddenBelow()
            })
        }
        updateHiddenBelow()
    }

    /// Distance from the top of the content to the top of the visible area.
    private func offsetFromTop(_ scrollView: NSScrollView) -> CGFloat {
        let clip = scrollView.contentView
        guard let document = scrollView.documentView else { return 0 }
        return document.isFlipped ? clip.bounds.minY : document.frame.height - clip.bounds.maxY
    }

    private func updateHiddenBelow() {
        var hidden = 0
        if let scrollView {
            let stride = StripView.cardHeight + StripView.spacing
            let visibleBottom = offsetFromTop(scrollView) + scrollView.contentView.bounds.height - StripView.padding
            let fullRows = max(0, Int(((visibleBottom + StripView.spacing) / stride).rounded(.down)))
            hidden = max(0, itemCount - fullRows * StripView.columns)
        }
        if hiddenBelow != hidden { hiddenBelow = hidden }
    }

    /// Scrolls down by the visible height less one row, so the last visible row stays in view.
    func scrollPageDown() {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let step = max(StripView.cardHeight, clip.bounds.height - StripView.cardHeight - StripView.spacing)
        let maxY = max(0, document.frame.height - clip.bounds.height)
        var origin = clip.bounds.origin
        origin.y = min(max(0, origin.y + step * (document.isFlipped ? 1 : -1)), maxY)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            clip.animator().setBoundsOrigin(origin)
        }
        scrollView.reflectScrolledClipView(clip)
    }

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
        guard let scrollView, let document = scrollView.documentView else { return }
        let now = Date()
        let dt = now.timeIntervalSince(last)
        last = now
        let clip = scrollView.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        var origin = clip.bounds.origin
        // In an unflipped document view, y grows upward, so scrolling down lowers the origin.
        let delta = speed * dt * (document.isFlipped ? 1 : -1)
        let y = min(max(0, origin.y + delta), maxY)
        guard y != origin.y else { return }
        origin.y = y
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        onScroll?()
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
