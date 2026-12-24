import CoreGraphics
import Testing
@testable import KosmosCore

private let a = CGRect(x: 0, y: 0, width: 800, height: 600)
private let moved = CGRect(x: 100, y: 0, width: 800, height: 600)

private func write(_ frame: CGRect) -> BatchOrder.Write { (.frame(frame), frame) }

@Test func aBatchWithNoWriteLandingGoesAtOnce() {
    var order = BatchOrder()
    let batch = order.add(show: [1, 2], hide: [3])
    let now = order.write([:])
    #expect(now.isEmpty)
    let ready = order.ready { _ in false }
    #expect(ready == [batch])
    #expect(!order.isWaiting)
}

@Test func aBatchWaitsForTheWritesOfTheWindowsItRevealsAndLaterBatchesWaitBehindIt() {
    var order = BatchOrder()
    let first = order.add(show: [1], hide: [2])
    var ready = order.ready { $0 == 1 }
    #expect(ready.isEmpty)
    let second = order.add(show: [2], hide: [3])
    ready = order.ready { $0 == 1 }
    #expect(ready.isEmpty)
    #expect(order.isWaiting)
    ready = order.ready { _ in false }
    #expect(ready == [first, second])
}

@Test func aWindowABatchConcealsIsWrittenAtTheBatchsEnd() {
    var order = BatchOrder()
    let batch = order.add(show: [1], hide: [2])
    var now = order.write([1: write(a), 2: write(a)])
    #expect(now.keys.sorted() == [1])
    let ready = order.ready { _ in false }
    #expect(ready == [batch])
    // A later write joins the one waiting, so the app takes the whole frame first.
    now = order.write([2: (.position(moved.origin), moved)])
    #expect(now.isEmpty)
    let released = order.done(batch.number)
    #expect(released.count == 1)
    #expect(released[2]?.write == .frame(moved))
    #expect(released[2]?.target == moved)
    now = order.write([2: write(a)])
    #expect(now.count == 1)
}

@Test func aRevealWaitsForAWriteHeldByAnEarlierBatchButNotByALaterOne() {
    var order = BatchOrder()
    // Concealed by the first and revealed by the second: its write goes at the first's end,
    // and the second waits for it.
    let first = order.add(show: [], hide: [1])
    var now = order.write([1: write(a)])
    #expect(now.isEmpty)
    var ready = order.ready { _ in false }
    #expect(ready == [first])
    let second = order.add(show: [1], hide: [])
    ready = order.ready { _ in false }
    #expect(ready.isEmpty)
    var released = order.done(first.number)
    #expect(released[1] != nil)
    ready = order.ready { _ in false }
    #expect(ready == [second])
    _ = order.done(second.number)
    // Revealed by the third and concealed again by the fourth, after whose end its write goes.
    let third = order.add(show: [2], hide: [])
    let fourth = order.add(show: [], hide: [2])
    now = order.write([2: write(moved)])
    #expect(now.isEmpty)
    ready = order.ready { _ in false }
    #expect(ready == [third, fourth])
    released = order.done(third.number)
    #expect(released.isEmpty)
    released = order.done(fourth.number)
    #expect(released[2]?.target == moved)
}

@Test func aSwitchAwayDuringAWaitSendsBothBatchesAtOnce() {
    var order = BatchOrder()
    // move-node-to-workspace --focus-follows-window to 2 waits for window 1's write; the
    // switch back to 1 conceals window 1 again, so neither waits.
    let follow = order.add(show: [1], hide: [3])
    var ready = order.ready { $0 == 1 }
    #expect(ready.isEmpty)
    let back = order.add(show: [3], hide: [1])
    ready = order.ready { $0 == 1 }
    #expect(ready == [follow, back])
}

@Test func aWriteWaitsUntilNoBatchNotDoneConcealsItsWindow() {
    var order = BatchOrder()
    let first = order.add(show: [], hide: [1])
    let now = order.write([1: write(a)])
    #expect(now.isEmpty)
    var ready = order.ready { _ in false }
    #expect(ready == [first])
    let second = order.add(show: [1], hide: [])
    let third = order.add(show: [], hide: [1])
    var released = order.done(first.number)
    #expect(released.isEmpty)
    ready = order.ready { _ in false }
    #expect(ready == [second, third])
    released = order.done(second.number)
    #expect(released.isEmpty)
    released = order.done(third.number)
    #expect(released[1]?.target == a)
}

@Test func waitingShowAndWaitingHideReportOnlyUnsentBatches() {
    var order = BatchOrder()
    let first = order.add(show: [2], hide: [1])
    let second = order.add(show: [3], hide: [1, 4])
    #expect(order.waitingShow == [2, 3])
    #expect(order.waitingHide == [1, 4])

    // First batch is ready (window 2 landed), second waits for window 3's write.
    let ready = order.ready { $0 == 3 }
    #expect(ready == [first])
    #expect(order.next == second)
    #expect(order.waitingShow == [3])
    // Window 1 is already in the sent first batch, so only window 4 waits for the second batch.
    #expect(order.waitingHide == [4])

    _ = order.done(first.number)
    #expect(order.ready { _ in false } == [second])
    #expect(order.waitingShow.isEmpty)
    #expect(order.waitingHide.isEmpty)
}

@Test func aWindowCountsAsConcealedFromItsBatchsAddToItsEnd() {
    var order = BatchOrder()
    let waiting = order.add(show: [1], hide: [2])
    // Waiting for window 1's write, the batch already counts for window 2.
    #expect(order.ready { $0 == 1 }.isEmpty)
    #expect(order.conceals(2))
    #expect(!order.conceals(1))
    #expect(order.ready { _ in false } == [waiting])
    #expect(order.conceals(2))
    _ = order.done(waiting.number)
    #expect(!order.conceals(2))
}

@Test func theFirstBatchWaitingIsCheckedAgainWhenItsFirstWriteStillLandingEnds() {
    var order = BatchOrder()
    let ends: [WindowID: ContinuousClock.Instant] = [1: t0 + .seconds(1), 2: t0 + .milliseconds(500), 3: t0 + .milliseconds(200)]
    #expect(order.recheck(landing: { _ in true }, ends: { ends[$0] }) == nil)
    _ = order.add(show: [1, 2], hide: [3])
    _ = order.add(show: [3], hide: [])
    // Window 3's write holds only the second batch, which waits behind the first.
    let landing: (WindowID) -> Bool = { _ in true }
    #expect(order.ready(landing: landing).isEmpty)
    #expect(order.recheck(landing: landing, ends: { ends[$0] }) == t0 + .milliseconds(500))
    #expect(order.recheck(landing: { $0 == 1 }, ends: { ends[$0] }) == t0 + .seconds(1))
    let first = order.ready { $0 == 3 }
    #expect(first.count == 1)
    #expect(order.recheck(landing: { $0 == 3 }, ends: { ends[$0] }) == t0 + .milliseconds(200))
}

@Test func aBatchHeldOnlyByAWriteWaitingForAnEarlierBatchHasNoRecheck() {
    var order = BatchOrder()
    let first = order.add(show: [], hide: [1])
    _ = order.write([1: write(a)])
    #expect(order.ready { _ in false } == [first])
    _ = order.add(show: [1], hide: [])
    #expect(order.ready { _ in false }.isEmpty)
    // The first batch's end releases the write, and the reveal is checked again then.
    #expect(order.recheck(landing: { _ in false }, ends: { _ in t0 }) == nil)
}

@Test func aPeeksEndGoesAheadOfTheBatchesWaitingAndHoldsItsWriteBackAndTheSwitchThatShowsIt() {
    var order = BatchOrder()
    // A switch waits for window 1's write while window 7 is out for a peek.
    let waiting = order.add(show: [1], hide: [2])
    #expect(order.ready { $0 == 1 }.isEmpty)
    let end = order.addSent(hide: [7])
    #expect(order.lastNumber == waiting.number)
    #expect(order.conceals(7) && !order.reveals(7))
    #expect(order.reveals(1) && !order.reveals(2))
    // Its write back waits for it, and a switch that shows 7 waits for that write.
    #expect(order.write([7: write(a)]).isEmpty)
    let shows = order.add(show: [7], hide: [])
    #expect(order.lastNumber == shows.number)
    #expect(order.ready { _ in false } == [waiting])
    #expect(order.ready { _ in false }.isEmpty)
    let released = order.done(end.number)
    #expect(released[7]?.target == a)
    #expect(order.ready { $0 == 7 }.isEmpty)
    #expect(order.ready { _ in false } == [shows])
}
