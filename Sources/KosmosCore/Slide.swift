import CoreGraphics

/// The frame a window shows at through its Space's transform, and the Space's alpha
/// (docs/evidence/slides.md).
public struct Slide: Equatable, Sendable {
    public static let moveDuration = 0.38
    public static let popDuration = 0.41
    public static let popScale: CGFloat = 0.87

    public let from: CGRect
    public let to: CGRect
    public let fromAlpha: Double
    /// Seconds, on the clock the caller passes to `shown`.
    public let start: Double
    public let duration: Double

    public static func move(from shown: CGRect, alpha: Double = 1, to target: CGRect, at now: Double) -> Slide {
        Slide(from: shown, to: target, fromAlpha: alpha, start: now, duration: moveDuration)
    }

    public static func pop(to frame: CGRect, at now: Double) -> Slide {
        Slide(from: frame.scaled(popScale), to: frame, fromAlpha: 0, start: now, duration: popDuration)
    }

    public func isOver(at now: Double) -> Bool { now >= start + duration }

    public func shown(at now: Double) -> (frame: CGRect, alpha: Double) {
        let s = Self.ease(duration > 0 ? (now - start) / duration : 1)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * s }
        return (CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
                       width: mix(from.width, to.width), height: mix(from.height, to.height)),
                fromAlpha + (1 - fromAlpha) * s)
    }

    public func retargeted(to target: CGRect, at now: Double) -> Slide {
        let (frame, alpha) = shown(at: now)
        return .move(from: frame, alpha: alpha, to: target, at: now)
    }

    /// Maps where a point shows to the window's point, in the window's own coordinates with
    /// the origin at its top left and y down, as kosmos_space_set_transform takes it.
    public static func transform(showing shown: CGRect, at actual: CGRect) -> CGAffineTransform {
        let sx = actual.width / shown.width, sy = actual.height / shown.height
        return CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: (actual.minX - shown.minX) * sx, ty: (actual.minY - shown.minY) * sy)
    }

    /// cubic-bezier(0.23, 1, 0.32, 1): the curve's y where its x is `t`.
    public static func ease(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        func bezier(_ p1: Double, _ p2: Double, _ u: Double) -> Double {
            3 * (1 - u) * (1 - u) * u * p1 + 3 * (1 - u) * u * u * p2 + u * u * u
        }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if bezier(0.23, 0.32, mid) < t { low = mid } else { high = mid }
        }
        return bezier(1, 1, (low + high) / 2)
    }
}

extension CGRect {
    /// The rectangle scaled by `factor` about its center.
    public func scaled(_ factor: CGFloat) -> CGRect {
        insetBy(dx: width * (1 - factor) / 2, dy: height * (1 - factor) / 2)
    }
}
