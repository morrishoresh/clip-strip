import AppKit
import ServiceManagement
import SwiftUI

// View state uses ObservableObjects: @State is a macro whose plugin ships only with Xcode,
// not the Command Line Tools that build.sh uses.

/// Selected card: follows the pointer, or the arrow keys via AppDelegate's key monitor.
final class StripSelection: ObservableObject {
    @Published var index = 0
    /// Bumped on keyboard moves only, so those scroll the strip to the selection but pointer moves don't.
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

    /// A drag from another app is over the strip.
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


/// Horizontal strip of recent clipboard items.
struct StripView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var selection: StripSelection
    let onPaste: (ClipItem) -> Void

    @StateObject private var footer = FooterState()
    @StateObject private var scroller = StripScroller()

    static let cardWidth: CGFloat = 150
    private static let spacing: CGFloat = 10
    private static let padding: CGFloat = 12
    private static let visibleCards = 6
    /// Pointer within this distance of either end of the strip scrolls it, faster nearer the end.
    private static let edgeZone: CGFloat = 70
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
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: Self.spacing) {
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
                    // Hover is tracked for the whole strip, not per card: when the row scrolls under a resting
                    // pointer, per-card hover would not update.
                    .onContinuousHover { phase in
                        if case .active(let point) = phase { scroller.pointerX = point.x } else { scroller.pointerX = nil }
                        pointerMoved(width: geo.size.width)
                    }
                    .onAppear { scroller.onScroll = { pointerMoved(width: geo.size.width, scrolling: true) } }
                    .onDisappear { scroller.setSpeed(0) }
                    .onChange(of: selection.keyboardMoves) { _ in
                        guard store.items.indices.contains(selection.index) else { return }
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(store.items[selection.index].id) }
                    }
                }
                }
                .frame(height: 170)
            }

            Divider()

            HStack {
                Toggle("Launch at Login", isOn: $footer.launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: footer.launchAtLogin, perform: setLaunchAtLogin)
                Spacer()
                if !store.items.isEmpty {
                    Text(selection.marked.isEmpty ? "⌘-click selects · ← → Return" : "\(selection.marked.count) selected · drag to an app")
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

    /// Selects the card under the pointer and sets the edge-scrolling speed.
    private func pointerMoved(width: CGFloat, scrolling: Bool = false) {
        guard let x = scroller.pointerX, !store.items.isEmpty else {
            scroller.setSpeed(0)
            return
        }
        let stride = Self.cardWidth + Self.spacing
        let i = Int(((x + scroller.offset - Self.padding - Self.cardWidth / 2) / stride).rounded())
        let index = min(max(i, 0), store.items.count - 1)
        if selection.index != index { selection.index = index }
        guard !scrolling else { return }
        let zone = Self.edgeZone
        let left = max(0, (zone - x) / zone), right = max(0, (x - (width - zone)) / zone)
        scroller.setSpeed(Self.maxScrollSpeed * (right * right - left * left))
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
        let cards = CGFloat(min(max(store.items.count, 3), Self.visibleCards))
        return cards * Self.cardWidth + (cards - 1) * Self.spacing + 24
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
        .frame(width: StripView.cardWidth)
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

/// Scrolls the strip's underlying NSScrollView continuously while the pointer rests near either end.
/// Ported from folio's Filmstrip.
private final class StripScroller: ObservableObject {
    weak var scrollView: NSScrollView?
    var onScroll: (() -> Void)?
    /// Pointer x in the strip's visible area, while over it.
    var pointerX: CGFloat?
    private var speed: CGFloat = 0
    private var timer: Timer?
    private var last = Date()

    var offset: CGFloat { scrollView?.contentView.bounds.origin.x ?? 0 }

    /// Points per second; negative scrolls left, 0 stops.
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
        let maxX = max(0, document.frame.width - clip.bounds.width)
        var origin = clip.bounds.origin
        let x = min(max(0, origin.x + speed * dt), maxX)
        guard x != origin.x else { return }
        origin.x = x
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
