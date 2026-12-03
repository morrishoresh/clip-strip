import AppKit

/// Polls the general pasteboard and keeps the most recent items, newest first, saved by ClipHistory.
final class ClipboardStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    private let pasteboard = NSPasteboard.general
    private let capacity = 50
    private var lastChangeCount: Int
    private var timer: Timer?
    private let history = ClipHistory()

    init() {
        items = history.load()
        lastChangeCount = pasteboard.changeCount
        // The pasteboard has no change notification; polling changeCount is the standard approach.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // At launch the pasteboard usually holds an item already in the history; it stays where it is.
        add(from: pasteboard, movingExisting: false)
    }

    private func poll() {
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        add(from: pasteboard)
    }

    /// Records the contents of `pasteboard` (the general one, or a drag's), crediting the frontmost app.
    /// Returns false when there is nothing recordable.
    @discardableResult
    func add(from pasteboard: NSPasteboard, movingExisting: Bool = true) -> Bool {
        let source = NSWorkspace.shared.frontmostApplication
        guard let item = ClipItem(pasteboard: pasteboard, source: source) else { return false }

        // Recording something already in the history moves it to the front.
        if let existing = items.first(where: { $0.fingerprint == item.fingerprint }) {
            if movingExisting { moveToFront(existing) }
        } else {
            items.insert(item, at: 0)
            if items.count > capacity { items.removeLast(items.count - capacity) }
            history.save(items)
        }
        return true
    }

    /// Puts `item` on the pasteboard and moves it to the front.
    func copy(_ item: ClipItem) {
        copy([item])
    }

    /// Puts all of `items` on the pasteboard, in order, and moves them to the front in that order.
    func copy(_ items: [ClipItem]) {
        guard !items.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(items.flatMap { $0.pasteboardItems() })
        lastChangeCount = pasteboard.changeCount
        for item in items.reversed() { moveToFront(item) }
    }

    func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        history.save(items)
    }

    func clear() {
        items.removeAll()
        history.save(items)
    }

    private func moveToFront(_ item: ClipItem) {
        item.touch()
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        history.save(items)
    }
}
