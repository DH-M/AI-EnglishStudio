import Foundation

/// All values are in the host's local, safe-area coordinate system. Obstacles must
/// comprise every currently actionable control/hotspot, not just visual decoration.
public enum AI08OverlayGeometry {
    public static let diameter: CGFloat = 52
    public static let margin: CGFloat = 8
    public static func origin(in bounds: CGRect, avoiding obstacles: [CGRect],
                              near desired: CGPoint? = nil) -> CGPoint? {
        let usable = bounds.insetBy(dx: margin, dy: margin)
        guard !bounds.isNull, bounds.width.isFinite, bounds.height.isFinite,
              usable.width >= diameter, usable.height >= diameter else { return nil }
        let expanded = obstacles.filter { !$0.isNull && !$0.isEmpty }.map { $0.insetBy(dx: -margin, dy: -margin) }
        let low = usable.minY, high = usable.maxY - diameter
        let sides = [usable.maxX - diameter, usable.minX]
        let target = desired ?? CGPoint(x: sides[0], y: high)
        let yCandidates = [min(high, max(low, target.y)), high, low] +
            expanded.flatMap { [$0.minY - diameter - 1, $0.maxY + 1] }
        var best: (CGPoint, CGFloat)?
        for x in sides {
            for y in yCandidates where y >= low && y <= high {
                let frame = CGRect(x: x, y: y, width: diameter, height: diameter)
                guard !expanded.contains(where: { $0.intersects(frame) }) else { continue }
                let score = (x-target.x)*(x-target.x) + (y-target.y)*(y-target.y)
                if best == nil || score < best!.1 { best = (frame.origin, score) }
            }
        }
        return best?.0 // nil = toolbar. Never place on top of recording, submit or room targets.
    }
}
