import AppKit
import XCTest

final class TouchBarVisibilityTests: XCTestCase {
    func testSetShownInBarResizesScrollStackAndTogglesStandaloneView() {
        let widget = NSView()
        widget.translatesAutoresizingMaskIntoConstraints = false
        widget.widthAnchor.constraint(equalToConstant: 40).isActive = true
        widget.heightAnchor.constraint(equalToConstant: 30).isActive = true
        widget.isHidden = true
        let stack = NSStackView(views: [widget])
        let scroll = NSScrollView(frame: CGRect(origin: .zero, size: stack.fittingSize))
        scroll.documentView = stack
        XCTAssertEqual(stack.frame.width, 0)

        widget.setShownInBar(true)
        XCTAssertFalse(widget.isHidden)
        XCTAssertEqual(stack.frame.width, 40)

        widget.setShownInBar(false)
        XCTAssertTrue(widget.isHidden)
        XCTAssertEqual(stack.frame.width, 0)

        let standalone = NSView()
        standalone.isHidden = true
        standalone.setShownInBar(true)
        XCTAssertFalse(standalone.isHidden)
    }
}
