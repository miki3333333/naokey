import AzooKeyUtils
import KeyboardViews
import SwiftUI
import UIKit
import XCTest

/// Draws the real keyboard view at the width of an iPhone 17e and saves one picture per screen.
/// The pictures are for looking at; the layout itself is checked by the layout tests.
@MainActor
final class KeyboardScreenshotTests: XCTestCase {
    private static let width: CGFloat = 390

    func testSaveScreenshots() throws {
        SemiStaticStates.shared.setNeedsInputModeSwitchKey(false)
        SemiStaticStates.shared.setScreenWidth(Self.width)
        let directory = URL(
            fileURLWithPath: ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] ?? NSTemporaryDirectory(),
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let screens: [(name: String, route: [KeyboardTab.ExistentialTab])] = [
            ("japanese", [.qwerty_hira]),
            ("english", [.qwerty_abc]),
            ("numbers", [.qwerty_hira, .qwerty_numbers]),
            ("symbols", [.qwerty_hira, .qwerty_numbers, .qwerty_symbols])
        ]
        for screen in screens {
            let image = try render(screen.route)
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: directory.appendingPathComponent("\(screen.name).png"))
            let attachment = XCTAttachment(image: image)
            attachment.name = screen.name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func render(_ route: [KeyboardTab.ExistentialTab]) throws -> UIImage {
        let states = VariableStates(
            interfaceWidth: Self.width,
            orientation: .vertical,
            clipboardHistoryManagerConfig: ClipboardHistoryManagerConfig(),
            tabManagerConfig: TabManagerConfig(),
            userDefaults: UserDefaults.standard,
            layoutIdiom: .phone
        )
        for tab in route {
            states.setTabForPreview(tab)
        }
        let height = Design.keyboardHeight(context: states.layoutContext) + Design.keyboardScreenBottomPadding
        let view = KeyboardView<AzooKeyKeyboardViewExtension>()
            .environmentObject(states)
            .themeEnvironment(AzooKeySpecificTheme.default)
            .environment(\.showMessage, false)
            .frame(width: Self.width, height: height)
        let controller = UIHostingController(rootView: view)
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .systemGray5

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: Self.width, height: height)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
        }
        window.layoutIfNeeded()
        // Give SwiftUI a few run loop turns to finish drawing.
        RunLoop.main.run(until: Date().addingTimeInterval(1))

        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        return renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }
}
