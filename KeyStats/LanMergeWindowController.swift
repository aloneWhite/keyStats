import Cocoa

final class LanMergeWindowController: NSWindowController {
    static let shared = LanMergeWindowController()

    private init() {
        let viewController = LanMergeViewController()
        let window = NSWindow(contentViewController: viewController)
        window.title = NSLocalizedString("lanMerge.title", comment: "")
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 520, height: 380))
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
