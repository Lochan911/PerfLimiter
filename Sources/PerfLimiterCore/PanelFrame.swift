import CoreGraphics

/// The frame of the menu-bar panel for a given content height.
public enum PanelFrame {
    /// Same top edge, left edge and width, new height. Nil when nothing needs to change or the content has no size yet.
    public static func fitted(_ f: CGRect, to content: CGFloat) -> CGRect? {
        guard content.isFinite, content >= 40, abs(f.height - content) > 0.5 else { return nil }
        return CGRect(x: f.minX, y: f.maxY - content, width: f.width, height: content)
    }
    /// How tall the panel may get: from its own top edge down to the usable end of the screen it is on.
    /// Nil while it is on no screen, for example right after a monitor was unplugged: then the last value stays.
    public static func room(under f: CGRect, on visible: CGRect?) -> CGFloat? {
        guard let v = visible, v.height > 0, f.maxY.isFinite else { return nil }
        let top = f.maxY > v.minY && f.maxY < v.maxY ? f.maxY : v.maxY
        return max(320, (top - v.minY - 12).rounded(.down))
    }
}
