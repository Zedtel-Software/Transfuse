import XCTest
@testable import TransfuseAPI

final class PlayQueueTests: XCTestCase {
    private struct Song: Identifiable, Equatable { let id: String }
    private func songs(_ names: String...) -> [Song] { names.map(Song.init) }
    private func ids(_ queue: PlayQueue<Song>) -> [String] { queue.items.map(\.id) }

    func testNextPreviousAndRepeat() {
        var queue = PlayQueue<Song>()
        XCTAssertNil(queue.current)
        queue.replace(with: songs("a", "b", "c"), startAt: 1)
        XCTAssertEqual(queue.current?.id, "b")
        XCTAssertEqual(queue.nextIndex(), 2)
        XCTAssertEqual(queue.previousIndex(position: 1), 0)
        XCTAssertNil(queue.previousIndex(position: 10), "past 3 s, Previous restarts the song")

        queue.move(to: 2)
        XCTAssertNil(queue.nextIndex(), "the end without repeat")
        XCTAssertNil(queue.indexAfterFinishing())
        queue.cycleRepeat()
        XCTAssertEqual(queue.repeatMode, .all)
        XCTAssertEqual(queue.nextIndex(), 0, "repeat all wraps")
        queue.cycleRepeat()
        XCTAssertEqual(queue.repeatMode, .one)
        XCTAssertEqual(queue.indexAfterFinishing(), 2, "repeat one plays it again")
        XCTAssertNil(queue.nextIndex(), "but Next still moves on (and stops at the end)")
        queue.cycleRepeat()
        XCTAssertEqual(queue.repeatMode, .off)
        queue.move(to: 9)
        XCTAssertEqual(queue.index, 2, "moving out of range is ignored")
    }

    func testPlayNextAndAddToQueue() {
        var queue = PlayQueue<Song>()
        queue.append(songs("x"))
        XCTAssertEqual(ids(queue), ["x"], "adding to an empty queue starts one")
        queue.replace(with: songs("a", "b", "c"))
        queue.insertNext(songs("n1", "n2"))
        XCTAssertEqual(ids(queue), ["a", "n1", "n2", "b", "c"])
        queue.append(songs("z"))
        XCTAssertEqual(ids(queue), ["a", "n1", "n2", "b", "c", "z"])
        XCTAssertEqual(queue.upcoming.map(\.id), ["n1", "n2", "b", "c", "z"])
    }

    func testShuffleKeepsCurrentAndRestoresOrder() {
        var queue = PlayQueue<Song>()
        let all = (1...30).map { Song(id: "s\($0)") }
        queue.replace(with: all, startAt: 4)
        queue.toggleShuffle()
        XCTAssertTrue(queue.isShuffled)
        XCTAssertEqual(queue.current?.id, "s5", "the playing song keeps playing")
        XCTAssertEqual(queue.index, 0)
        XCTAssertEqual(Set(ids(queue)), Set(all.map(\.id)))
        XCTAssertNotEqual(ids(queue), ["s5"] + all.map(\.id).filter { $0 != "s5" }, "30 songs shuffle into another order")

        // Play Next while shuffled lands after the current song both ways.
        queue.insertNext(songs("next"))
        XCTAssertEqual(queue.upcoming.first?.id, "next")
        queue.append(songs("last"))
        queue.move(to: 3)
        let playing = queue.current?.id
        queue.toggleShuffle()
        XCTAssertFalse(queue.isShuffled)
        XCTAssertEqual(queue.current?.id, playing, "still on the same song")
        let restored = ids(queue)
        XCTAssertEqual(Array(restored.prefix(6)), ["s1", "s2", "s3", "s4", "s5", "next"])
        XCTAssertEqual(restored.last, "last")
        XCTAssertEqual(restored.count, 32)
    }

    func testReplaceClampsStart() {
        var queue = PlayQueue<Song>()
        queue.replace(with: songs("a", "b"), startAt: 7)
        XCTAssertEqual(queue.current?.id, "b")
        queue.toggleShuffle()
        queue.replace(with: songs("c"))
        XCTAssertFalse(queue.isShuffled, "a new queue starts unshuffled")
        queue.clear()
        XCTAssertNil(queue.current)
    }
}
