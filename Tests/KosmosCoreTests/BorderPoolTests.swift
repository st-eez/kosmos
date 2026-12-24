import CoreGraphics
import Testing
@testable import KosmosCore

private let left = Monitor(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
private let right = Monitor(id: 2, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800))
private let blue = BorderColor(hex: "#7aa2f7")!
private let from = CGRect(x: 100, y: 100, width: 500, height: 300)
private let to = CGRect(x: 1200, y: 100, width: 500, height: 300)

private struct Pooled: Equatable {
    let number: Int
    let display: DisplayID
}

private final class Maker {
    var made: [Pooled] = []

    func make(_ display: DisplayID, _: CGRect) -> Pooled {
        made.append(Pooled(number: made.count + 1, display: display))
        return made.last!
    }
}

private func shown(_ frame: CGRect) -> ShownBorder {
    let border = Border(around: frame, radius: 16, width: 2, color: blue, displays: [left, right])!
    return ShownBorder(border: border, level: 0)
}

@Test func bordersReuseSpareWindowsPerDisplayAndPutBackOnDisplayChangeOrClose() {
    var pool = BorderPool<Pooled>()
    let maker = Maker()
    let onLeft = Pooled(number: 1, display: 1)
    let start = shown(from)
    #expect(pool.show([9: start], fullscreen: [], make: maker.make) == [.orderIn(onLeft, target: 9, start)])
    #expect(pool.ordered(below: 9) == [onLeft])

    let updated = shown(CGRect(x: 120, y: 100, width: 500, height: 300))
    #expect(pool.show([9: updated], fullscreen: [], make: maker.make) == [.show(onLeft, target: 9, updated)])

    // Moving to another display puts the left window back in its pool and creates one for right.
    let onRight = Pooled(number: 2, display: 2)
    let moved = shown(to)
    #expect(pool.show([9: moved], fullscreen: [], make: maker.make) == [.putBack(onLeft), .orderIn(onRight, target: 9, moved)])
    #expect(pool.ordered(below: 9) == [onRight])

    // Another target on the left display reuses the pooled left window instead of creating a third.
    #expect(pool.show([9: moved, 8: start], fullscreen: [], make: maker.make) == [.orderIn(onLeft, target: 8, start), .show(onRight, target: 9, moved)])
    #expect(maker.made.count == 2)

    // Clearing puts both windows back into their pools.
    let steps = pool.show([:], fullscreen: [], make: maker.make)
    #expect(Set(steps.compactMap { if case .putBack(let w) = $0 { w.number } else { nil } }) == [1, 2])
    #expect(pool.ordered(below: 9).isEmpty && pool.ordered(below: 8).isEmpty)
}

@Test func borderWaitsForSpaceMoveOnADisplayThatMayShowAFullscreenSpace() {
    var pool = BorderPool<Pooled>()
    let maker = Maker()
    let onRight = Pooled(number: 1, display: 2)
    let first = shown(to)
    #expect(pool.show([9: first], fullscreen: [2], make: maker.make) == [.wait(onRight, target: 9)])
    #expect(pool.ordered(below: 9).isEmpty)

    // Updates while waiting refresh the queued border without ordering in early.
    let later = shown(CGRect(x: 1250, y: 100, width: 500, height: 300))
    #expect(pool.show([9: later], fullscreen: [2], make: maker.make).isEmpty)
    #expect(pool.moved(onRight, of: 9) == later)
    #expect(pool.moved(onRight, of: 9) == nil)
    #expect(pool.ordered(below: 9) == [onRight])
}
