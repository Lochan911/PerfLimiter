import CoreGraphics

/// The frame of the menu-bar panel for a given content height.
public enum PanelFrame {
    /// Same top edge, left edge and width, new height. Nil when nothing needs to change or the content has no size yet.
    public static func fitted(_ f: CGRect, to content: CGFloat) -> CGRect? {
        guard content.isFinite, content >= 40, abs(f.height - content) > 0.5 else { return nil }
        return CGRect(x: f.minX, y: f.maxY - content, width: f.width, height: content)
    }
}
