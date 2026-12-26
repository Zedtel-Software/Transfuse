import Foundation

/// The audio queue's rules, kept apart from AVPlayer so they can be tested anywhere: what plays
/// next, Play Next / Add to Queue, shuffle (and putting the order back), and repeat.
struct PlayQueue<Element: Identifiable> {
    enum Repeat: CaseIterable { case off, all, one }

    private(set) var items: [Element] = []
    private(set) var index = 0
    private(set) var isShuffled = false
    var repeatMode: Repeat = .off
    /// The order before shuffling.
    private var unshuffled: [Element] = []

    var current: Element? { items.indices.contains(index) ? items[index] : nil }
    var hasNext: Bool { index + 1 < items.count }
    var upcoming: ArraySlice<Element> { items.indices.contains(index) ? items[(index + 1)...] : [] }

    mutating func replace(with items: [Element], startAt start: Int = 0) {
        self.items = items
        index = items.isEmpty ? 0 : min(max(start, 0), items.count - 1)
        isShuffled = false
        unshuffled = []
    }

    mutating func clear() { replace(with: []) }

    mutating func insertNext(_ new: [Element]) {
        guard !items.isEmpty else { return replace(with: new) }
        items.insert(contentsOf: new, at: index + 1)
        if isShuffled {
            // Unshuffled, they follow the current item there too.
            let position = current.flatMap { c in unshuffled.firstIndex { $0.id == c.id } }.map { $0 + 1 } ?? unshuffled.count
            unshuffled.insert(contentsOf: new, at: position)
        }
    }

    mutating func append(_ new: [Element]) {
        guard !items.isEmpty else { return replace(with: new) }
        items += new
        if isShuffled { unshuffled += new }
    }

    /// Shuffles what's still to come (the current item stays first); off restores the order.
    mutating func toggleShuffle() {
        guard let current else { return }
        if isShuffled {
            items = unshuffled
            index = items.firstIndex { $0.id == current.id } ?? 0
            unshuffled = []
            isShuffled = false
        } else {
            unshuffled = items
            items = [current] + (items[..<index] + items[(index + 1)...]).shuffled()
            index = 0
            isShuffled = true
        }
    }

    mutating func cycleRepeat() {
        let all = Repeat.allCases
        repeatMode = all[(all.firstIndex(of: repeatMode)! + 1) % all.count]
    }

    /// Where Next goes (wrapping with repeat all); nil when there's nothing after.
    func nextIndex() -> Int? {
        if hasNext { return index + 1 }
        return repeatMode == .all && !items.isEmpty ? 0 : nil
    }

    /// Where playback continues when the current item ends on its own.
    func indexAfterFinishing() -> Int? {
        repeatMode == .one && current != nil ? index : nextIndex()
    }

    /// Previous: back one, or nil to restart the current item.
    func previousIndex(position: TimeInterval) -> Int? {
        position > 3 || index == 0 ? nil : index - 1
    }

    mutating func move(to i: Int) {
        guard items.indices.contains(i) else { return }
        index = i
    }
}
