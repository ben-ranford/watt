import AppKit
import SwiftUI

/// The connector asset layers share a 16-point canvas.
struct ChargerConnectorIcon: View {
    let connector: ChargerConnector

    private static let usbCPlug = asset("usb-c-plug")
    private static let usbCTail = asset("usb-c-tail")
    private static let magSafeHead = asset("magsafe-head")
    private static let magSafeTail = asset("magsafe-tail")

    var body: some View {
        ZStack {
            switch connector {
            case .usbC:
                layer(Self.usbCTail, y: 3.75)
                layer(Self.usbCPlug, y: -1.625)
            case .magSafe:
                layer(Self.magSafeTail, y: 2.25)
                layer(Self.magSafeHead, y: -1.75)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }

    private func layer(_ image: NSImage?, y: CGFloat) -> some View {
        image.map { Image(nsImage: $0).renderingMode(.template).offset(y: y) }
    }

    private static func asset(_ name: String) -> NSImage? {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        return bundle.url(forResource: name, withExtension: "svg", subdirectory: "ChargerConnectors")
            .flatMap(NSImage.init(contentsOf:))
    }
}
