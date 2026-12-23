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
    @Test func theRoomIsThatOfThePanelsOwnScreen() {
        let laptop = CGRect(x: 0, y: 80, width: 1728, height: 1000), above = CGRect(x: -400, y: 1117, width: 2560, height: 1415), left = CGRect(x: -1280, y: 300, width: 1280, height: 695)
        #expect(PanelFrame.room(under: CGRect(x: 1220, y: 200, width: 360, height: 880), on: laptop) == 988)
        #expect(PanelFrame.room(under: CGRect(x: 900, y: 1700, width: 360, height: 832), on: above) == 1403)
        #expect(PanelFrame.room(under: CGRect(x: -500, y: 400, width: 360, height: 595), on: left) == 683)
    }
    @Test func aTopEdgeBelowTheMenuBarLeavesLessRoom() { #expect(PanelFrame.room(under: CGRect(x: 0, y: 0, width: 360, height: 900), on: CGRect(x: 0, y: 0, width: 1512, height: 944)) == 888) }
    @Test func noScreenOrANonsenseOne() {
        #expect(PanelFrame.room(under: panel, on: nil) == nil); #expect(PanelFrame.room(under: panel, on: .zero) == nil)
        #expect(PanelFrame.room(under: panel, on: CGRect(x: 0, y: 0, width: 800, height: 200)) == 320)
        #expect(PanelFrame.room(under: CGRect(x: 0, y: 5000, width: 360, height: 900), on: CGRect(x: 0, y: 0, width: 1512, height: 944)) == 932)      // still at its old place
    }
}
