import CoreGraphics

/// Which border window draws each target's ring and each display's spare ones;
/// KosmosApp's `Borders` makes the AppKit calls each step names (docs/borders.md).
public struct BorderPool<Window: Equatable> {
    public enum Step: Equatable {
        /// Ordered out, into its display's pool.
        case putBack(Window)
        /// Ordered in below the target and moved to its Space.
        case orderIn(Window, target: WindowID, ShownBorder)
        /// Already ordered in below the target.
        case show(Window, target: WindowID, ShownBorder)
        /// On a display that may show a native fullscreen Space, ordered in only once its Space
        /// move is sent (`moved`).
        case wait(Window, target: WindowID)
    }

    /// Each window keeps to one display, as one moved to another display's Space before its new
    /// frame landed showed there at its old frame (docs/borders.md).
    private var rings: [WindowID: (window: Window, display: DisplayID)] = [:]
    private var spare: [DisplayID: [Window]] = [:]
    /// Rings on a display that may show a native fullscreen Space, ordered out until their
    /// Space move is sent, with what to show then.
    private var waiting: [WindowID: ShownBorder] = [:]

    public init() {}

    /// `fullscreen`: the displays that may show a native fullscreen Space.
    /// `make` makes a window for a display, given the display's frame.
    public mutating func show(_ shown: [WindowID: ShownBorder], fullscreen: Set<DisplayID>,
                              make: (DisplayID, CGRect) -> Window) -> [Step] {
        var steps: [Step] = []
        for target in rings.keys.sorted() {
            guard let ring = rings[target], shown[target]?.border.display != ring.display else { continue }
            rings[target] = nil
            waiting.removeValue(forKey: target)
            steps.append(putBack(ring.window, on: ring.display))
        }
        for target in shown.keys.sorted() {
            guard let next = shown[target] else { continue }
            let display = next.border.display
            if let ring = rings[target] {
                if waiting[target] != nil {
                    waiting[target] = next
                } else {
                    steps.append(.show(ring.window, target: target, next))
                }
            } else {
                let window = take(Monitor(id: display, frame: next.border.displayFrame), make)
                rings[target] = (window, display)
                if fullscreen.contains(display) {
                    waiting[target] = next
                    steps.append(.wait(window, target: target))
                } else {
                    steps.append(.orderIn(window, target: target, next))
                }
            }
        }
        return steps
    }

    /// What a waiting ring shows once its Space move is sent, unless it went back to its pool
    /// meanwhile.
    public mutating func moved(_ window: Window, of target: WindowID) -> ShownBorder? {
        guard rings[target]?.window == window else { return nil }
        return waiting.removeValue(forKey: target)
    }

    /// The target's border window ordered in below it, so a raise can order it below again.
    public func ordered(below target: WindowID) -> [Window] {
        guard waiting[target] == nil, let ring = rings[target] else { return [] }
        return [ring.window]
    }

    private mutating func take(_ monitor: Monitor, _ make: (DisplayID, CGRect) -> Window) -> Window {
        spare[monitor.id]?.popLast() ?? make(monitor.id, monitor.frame)
    }

    private mutating func putBack(_ window: Window, on display: DisplayID) -> Step {
        spare[display, default: []].append(window)
        return .putBack(window)
    }
}
