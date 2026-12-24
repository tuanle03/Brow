import SwiftUI
import XCTest
@testable import Brow

@MainActor
final class MarqueeTests: XCTestCase {
    private struct Player: View {
        @Namespace var namespace
        var body: some View { MusicPlayerView(albumArtNamespace: namespace) }
    }

    private func marquees(in view: NSView) -> Int {
        (String(describing: type(of: view)) == "MarqueeView" ? 1 : 0) + view.subviews.reduce(0) { $0 + marquees(in: $1) }
    }

    /// Where SwiftUI flattens its content, as in a `drawingGroup`, it draws a yellow
    /// "no entry" sign in place of an AppKit view and never makes the view.
    func testTheOpenPlayerShowsTitleAndArtist() async throws {
        let host = NSHostingView(rootView: Player().environmentObject(BrowViewModel()).frame(width: 600, height: 190))
        let window = NSWindow(contentRect: CGRect(x: -4000, y: -4000, width: 600, height: 190), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        for _ in 0..<100 where marquees(in: host) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThanOrEqual(marquees(in: host), 2)
    }
}
