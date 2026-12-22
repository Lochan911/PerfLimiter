import Testing
import CoreGraphics
@testable import PerfLimiterCore

@Suite struct PanelFrameTests {
    private let panel = CGRect(x: 1220, y: 52, width: 360, height: 1030)      // top edge at 1082, under the menu bar

    @Test func shorterContentKeepsTheTopEdge() {
        #expect(PanelFrame.fitted(panel, to: 877) == CGRect(x: 1220, y: 205, width: 360, height: 877))
    }
    @Test func tallerContentGrowsDownwards() {
        let f = PanelFrame.fitted(CGRect(x: 1220, y: 205, width: 360, height: 877), to: 982)
        #expect(f == CGRect(x: 1220, y: 100, width: 360, height: 982)); #expect(f?.maxY == 1082)
    }
    @Test func worksOnAScreenBelowTheMainOne() {
        #expect(PanelFrame.fitted(CGRect(x: -900, y: -1000, width: 360, height: 900), to: 700)?.maxY == -100)
    }
    @Test func nothingToDo() {
        #expect(PanelFrame.fitted(panel, to: 1030) == nil); #expect(PanelFrame.fitted(panel, to: 1030.4) == nil)
        for odd in [0, -5, 39, .infinity, .nan] as [CGFloat] { #expect(PanelFrame.fitted(panel, to: odd) == nil) }
    }
}
