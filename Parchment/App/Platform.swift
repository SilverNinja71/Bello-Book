import UIKit

/// What differs between BelloBook on an iPad and BelloBook on a Mac.
///
/// The Mac app is the same code built with Mac Catalyst. Most of it needs no changes; the few
/// things that do (no Apple Pencil, a mouse instead of a finger, the Mac's stricter rules about
/// which folders an app may open again later) ask this type which of the two they are running on.
enum Platform {

    /// True in the Mac app.
    static let isMac: Bool = {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }()

    /// "Mac" or "iPad", for wording such as "only on this iPad".
    static var device: String { isMac ? "Mac" : "iPad" }

    /// Touches made by hand: a finger on the screen, or a click with a mouse or trackpad.
    /// (A click arrives as its own kind of touch, on a Mac and on an iPad with a trackpad.)
    static let handTouches: [NSNumber] = [
        NSNumber(value: UITouch.TouchType.direct.rawValue),
        NSNumber(value: UITouch.TouchType.indirectPointer.rawValue),
    ]

    /// Touches made by Apple Pencil.
    static let pencilTouches: [NSNumber] = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]

    /// Asked for when the app opens a window. On a Mac a window can be dragged to any size, so
    /// this keeps it from getting too small for the page and its tools to fit.
    @MainActor
    static func prepareWindows() {
        guard isMac else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 620)
        }
    }
}

extension Notification.Name {
    /// Posted by the menu bar's Settings… command.
    static let belloBookShowSettings = Notification.Name("BelloBook.showSettings")
    /// Posted by the Page menu's zoom commands. Its object is how much to zoom by (1.25 is a
    /// step in), or nothing to go back to fitting the page's width.
    static let belloBookZoom = Notification.Name("BelloBook.zoom")
}
