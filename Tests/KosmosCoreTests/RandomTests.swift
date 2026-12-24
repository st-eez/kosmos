import CoreGraphics
import Testing
@testable import KosmosCore

/// After each random operation the workspace is sound, a failed operation changed nothing,
/// a move moved the window, the tiles tile the area, each window with a minimum longer than its
/// tile spills to it, and a balance gives each window its minimum when they fit.
@Test(arguments: 1...8 as ClosedRange<UInt64>)
func randomOperationsKeepTheInvariants(seed: UInt64) {
    var random = SplitMix64(state: seed)
    var workspace = Workspace()
    var nextWindow: WindowID = 1
    let gaps = Gaps(inner: 8, outer: Insets(top: 30, left: 8, bottom: 8, right: 8))
    let area = CGRect(x: 8, y: 30, width: 984, height: 562)
    var minimums: [WindowID: CGSize] = [:]

    func attempt(_ operation: (inout Workspace) -> Bool) {
        let before = workspace.detailed
        if !operation(&workspace) {
            #expect(workspace.detailed == before, "seed \(seed)")
        }
    }

    func returning(_ window: WindowID, _ operation: (inout Workspace) -> Bool) {
        let stale = workspace.hints.contains { $0.window == window && $0.edits != workspace.edits }
        let before = workspace.tileFrames(in: screen, gaps: gaps)
        attempt(operation)
        if stale, workspace.root.windows.contains(window) {
            #expect(keepsOnePoint(before, workspace.tileFrames(in: screen, gaps: gaps), returning: window), "seed \(seed)")
        }
    }

    for _ in 0..<4000 {
        let known = workspace.root.windows + workspace.floating + workspace.parked.map(\.window)
        let window = known.randomElement(using: &random) ?? 0
        let direction = [Direction.left, .right, .up, .down].randomElement(using: &random)!
        switch Int.random(in: 0..<35, using: &random) {
        case 0..<6:
            if known.count < 12 {
                workspace.insert(nextWindow)
                if Int.random(in: 0..<3, using: &random) == 0 {
                    minimums[nextWindow] = CGSize(width: Int.random(in: 0...400, using: &random), height: Int.random(in: 0...300, using: &random))
                }
                nextWindow += 1
            }
        case 6: attempt { $0.remove(window) }
        case 7: attempt { $0.park(window) }
        case 8, 9:
            for parked in workspace.parked.map(\.window).shuffled(using: &random).prefix(2) {
                returning(parked) {
                    $0.unpark([parked], in: screen, gaps: gaps)
                    return true
                }
            }
        case 10: attempt { $0.float(window) }
        case 11: returning(window) { $0.tile(window, in: screen, gaps: gaps) }
        case 12: workspace.focus(window)
        case 13, 14: attempt { $0.focus(direction, from: window) != nil }
        case 15..<20:
            let before = workspace.frames(in: screen, gaps: Gaps())
            var moved = false
            attempt {
                moved = $0.move(window, direction)
                return moved
            }
            // A fullscreen frame stays put. Random resizes can leave shares that round to
            // nothing, and passing such a window changes no frame.
            if moved, workspace.fullscreenWindow != window, before.values.allSatisfy({ !$0.isEmpty }) {
                #expect(workspace.frames(in: screen, gaps: Gaps())[window] != before[window], "seed \(seed)")
            }
        case 20, 21: attempt { $0.swap(window, direction) }
        case 22, 23: attempt { $0.joinWith(window, direction) }
        case 24, 25: attempt { $0.toggleLayout(window) }
        case 26..<29:
            let dimension = [ResizeDimension.width, .height, .smart].randomElement(using: &random)!
            let amount = CGFloat(Int.random(in: -300...300, using: &random))
            attempt { $0.resize(window, dimension, by: amount, in: screen, gaps: gaps) }
        case 29: attempt { $0.toggleFullscreen(window, frame: CGRect(x: 100, y: 80, width: 300, height: 200)) }
        case 30:
            workspace.balanceSizes()
            workspace.fit(nil, in: screen, gaps: gaps, minimums: minimums)
            let floor = CGSize(width: (Workspace.leastShare * area.width).rounded(.up),
                               height: (Workspace.leastShare * area.height).rounded(.up))
            let least = leastSize(of: workspace.root, minimums, floor: floor, gap: gaps.inner)
            if least.width <= area.width, least.height <= area.height {
                let tiles = workspace.tileFrames(in: screen, gaps: gaps)
                for (id, minimum) in minimums {
                    guard let tile = tiles[id] else { continue }
                    #expect(tile.width >= minimum.width.rounded(.up) && tile.height >= minimum.height.rounded(.up), "seed \(seed)")
                }
            }
        case 31: workspace.flattenWorkspaceTree()
        case 32:
            // A tab switch. The new tab inherits a tiled tab's minimum, as Session.replace gives it.
            let before = workspace.frames(in: screen, gaps: gaps)
            let parked = workspace.parked.contains { $0.window == window }
            attempt { $0.replace(window, with: nextWindow) }
            if workspace.contains(nextWindow) {
                if let minimum = minimums.removeValue(forKey: window), !parked { minimums[nextWindow] = minimum }
                var expected = before
                expected[nextWindow] = expected.removeValue(forKey: window)
                #expect(workspace.frames(in: screen, gaps: gaps) == expected, "seed \(seed)")
                nextWindow += 1
            }
        default:
            // Whatever the history, and with stale hints around, windows that leave and
            // come back in any order change nothing.
            let tiled = workspace.root.windows
            guard !tiled.isEmpty, workspace.fullscreenWindow == nil else { break }
            let before = workspace
            let leaving = tiled.shuffled(using: &random).prefix(Int.random(in: 1...min(3, tiled.count), using: &random))
            for window in leaving {
                if Bool.random(using: &random) { workspace.park(window) } else { workspace.float(window) }
            }
            for window in leaving.shuffled(using: &random) {
                if workspace.floating.contains(window) { workspace.tile(window) } else { workspace.unpark([window]) }
            }
            #expect(workspace.sameTree(as: before), "seed \(seed)")
        }

        #expect(workspace.validate().isEmpty, "seed \(seed)")
        let frames = workspace.frames(in: screen, gaps: gaps, minimums: minimums)
        #expect(Set(frames.keys) == Set(workspace.root.windows + [workspace.fullscreenWindow].compactMap { $0 }), "seed \(seed)")
        guard workspace.fullscreenWindow == nil else { continue }
        let tileFrames = workspace.tileFrames(in: screen, gaps: gaps)
        #expect(tileFrames.values.allSatisfy { $0.width >= 0 && $0.height >= 0 && area.contains($0) }, "seed \(seed)")
        #expect(tiles(tileFrames), "seed \(seed)")
        // Each window is at least its minimum, with its center on the screen. Across, it keeps
        // a tile edge, or has its center at the screen's edge; down, it keeps its top edge, or
        // has its center at the screen's bottom edge.
        for (id, frame) in frames {
            let tile = tileFrames[id]!, minimum = minimums[id] ?? .zero
            #expect(frame.width == max(tile.width, minimum.width.rounded(.up)), "seed \(seed)")
            #expect(frame.height == max(tile.height, minimum.height.rounded(.up)), "seed \(seed)")
            #expect(screen.contains(CGPoint(x: frame.midX, y: frame.midY)), "seed \(seed)")
            #expect(frame.minX == tile.minX || frame.maxX == tile.maxX
                        || [screen.minX, screen.maxX].contains { abs(frame.midX - $0) <= 1 }, "seed \(seed)")
            #expect(frame.minY == tile.minY || frame.minY < tile.minY && screen.maxY - frame.midY <= 1, "seed \(seed)")
        }
    }
}

/// With nothing else in between, the tree and every share come back. With other commands in
/// between, each stale return leaves every window that had a point with one.
@Test(arguments: 1...20 as ClosedRange<UInt64>)
func leavingAndReturningInAnyOrder(seed: UInt64) {
    var random = SplitMix64(state: seed)
    var workspace = Workspace()
    var nextWindow: WindowID = 1
    func shape(_ count: Int) {
        for _ in 0..<count {
            let tiled = workspace.root.windows
            let window = tiled.randomElement(using: &random) ?? 0
            let direction = [Direction.left, .right, .up, .down].randomElement(using: &random)!
            let amount = CGFloat(Int.random(in: -200...200, using: &random))
            switch Int.random(in: 0..<12, using: &random) {
            case 0, 1:
                if tiled.count < 10 {
                    workspace.insert(nextWindow)
                    nextWindow += 1
                }
            case 2: workspace.move(window, direction)
            case 3: workspace.joinWith(window, direction)
            case 4: workspace.toggleLayout(window)
            case 5: workspace.focus(window)
            case 6: workspace.resize(window, .smart, by: amount, in: screen, gaps: Gaps())
            case 7: workspace.swap(window, direction)
            case 8: workspace.layout(window, direction.orientation)
            case 9: workspace.moveEdge(window, direction, by: amount, in: screen, gaps: Gaps())
            case 10: workspace.balanceSizes()
            default: workspace.flattenWorkspaceTree()
            }
        }
    }
    for _ in 0..<40 {
        shape(12)
        let before = workspace
        let tiled = workspace.root.windows
        guard !tiled.isEmpty else { continue }
        let leaving = tiled.shuffled(using: &random).prefix(Int.random(in: 1...tiled.count, using: &random))
        for window in leaving {
            if Bool.random(using: &random) { workspace.park(window) } else { workspace.float(window) }
        }
        shape(Bool.random(using: &random) ? Int.random(in: 1...4, using: &random) : 0)
        for window in leaving.shuffled(using: &random) {
            let stale = workspace.hints.contains { $0.window == window && $0.edits != workspace.edits }
            let frames = workspace.tileFrames(in: screen, gaps: Gaps())
            if workspace.floating.contains(window) { workspace.tile(window) } else { workspace.unpark([window]) }
            if stale {
                #expect(keepsOnePoint(frames, workspace.tileFrames(in: screen, gaps: Gaps()), returning: window), "seed \(seed)")
            }
        }
        #expect(workspace.validate().isEmpty, "seed \(seed)")
        if workspace.edits == before.edits {
            #expect(workspace.sameTree(as: before), "seed \(seed)")
        }
    }
}

/// Whether every window that had a point along each axis still has one, and the returning
/// window got one.
func keepsOnePoint(_ before: [WindowID: CGRect], _ after: [WindowID: CGRect], returning window: WindowID) -> Bool {
    guard let returned = after[window], returned.width >= 1, returned.height >= 1 else { return false }
    return after.allSatisfy { id, frame in
        let floor = before[id].map { CGSize(width: min(1, $0.width), height: min(1, $0.height)) } ?? CGSize(width: 1, height: 1)
        return frame.width >= floor.width && frame.height >= floor.height
    }
}

/// Whether no two frames overlap.
func tiles(_ frames: [WindowID: CGRect]) -> Bool {
    let values = Array(frames.values)
    return values.indices.allSatisfy { index in
        values[(index + 1)...].allSatisfy { other in
            let overlap = values[index].intersection(other)
            return overlap.isNull || overlap.width * overlap.height == 0
        }
    }
}

/// The least size that gives each window in the container its minimum, and at least `floor`,
/// which no container's floor for a child exceeds.
func leastSize(of container: Container, _ minimums: [WindowID: CGSize], floor: CGSize, gap: CGFloat) -> CGSize {
    let sizes = container.children.map { child in
        switch child.kind {
        case .window(let id):
            let minimum = minimums[id] ?? .zero
            return CGSize(width: max(floor.width, minimum.width.rounded(.up)), height: max(floor.height, minimum.height.rounded(.up)))
        case .container(let nested):
            return leastSize(of: nested, minimums, floor: floor, gap: gap)
        }
    }
    let gaps = gap.rounded(.down) * CGFloat(max(0, sizes.count - 1))
    let widths = sizes.reduce(0) { $0 + $1.width }, heights = sizes.reduce(0) { $0 + $1.height }
    return container.orientation == .horizontal
        ? CGSize(width: widths + gaps, height: sizes.map(\.height).max() ?? 0)
        : CGSize(width: sizes.map(\.width).max() ?? 0, height: heights + gaps)
}
