import AppKit

/// Polls the general pasteboard and keeps the most recent items, newest first. In memory only.
final class ClipboardStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []

    private let pasteboard = NSPasteboard.general
    private let capacity = 50
    private var lastChangeCount: Int
    private var timer: Timer?

    init() {
        lastChangeCount = pasteboard.changeCount
        // The pasteboard has no change notification; polling changeCount is the standard approach.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll(force: true)
    }

    private func poll(force: Bool = false) {
        guard force || pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        let source = NSWorkspace.shared.frontmostApplication
        guard let item = ClipItem(pasteboard: pasteboard, source: source) else { return }

        // Copying something already in the history moves it to the front.
        if let existing = items.first(where: { $0.fingerprint == item.fingerprint }) {
            moveToFront(existing)
        } else {
            items.insert(item, at: 0)
            if items.count > capacity { items.removeLast(items.count - capacity) }
        }
    }

    /// Puts `item` on the pasteboard and moves it to the front.
    func copy(_ item: ClipItem) {
        item.write(to: pasteboard)
        lastChangeCount = pasteboard.changeCount
        moveToFront(item)
    }

    func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
    }

    func clear() {
        items.removeAll()
    }

    private func moveToFront(_ item: ClipItem) {
        item.touch()
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
    }
}
