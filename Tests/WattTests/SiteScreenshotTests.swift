import AppKit
import SwiftUI
import XCTest
@testable import Watt

/// Never becomes key, so system switches do not flip between the active and
/// inactive thumb while the site screenshots are captured.
private final class ScreenshotCaptureWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct ScreenshotError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Renders the pages and README screenshots from the SwiftUI views.
/// Sample readings only: this test never captures the desktop.
@MainActor
final class SiteScreenshotTests: XCTestCase {
    private let scale: CGFloat = 2
    private let menuBarSize = CGSize(width: 148, height: 28)

    private func panel(reading: PowerReading, platinum: Bool, scheme: ColorScheme) -> some View {
        let tokens = platinum ? PlatinumTokens.resolve(accent: .blue, colorScheme: scheme, increaseContrast: false) : nil
        return StatusPanelView(reading: reading, helperResponding: true, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
            .environment(\.wattTheme, platinum ? .platinum : .standard)
            .environment(\.platinumTokens, tokens)
            .environment(\.wattPalette, tokens.map(WattPalette.platinum) ?? .standard)
    }

    private func panelSize(reading: PowerReading, platinum: Bool, scheme: ColorScheme) -> CGSize {
        let content = panel(reading: reading, platinum: platinum, scheme: scheme)
            .environment(\.wattMotionSuppressed, true)
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US"))
        let host = NSHostingView(rootView: content)
        host.layoutSubtreeIfNeeded()
        let fitted = host.fittingSize
        return CGSize(width: WattSpacing.panelWidth, height: max(1, fitted.height.rounded(.up)))
    }

    private func screenshotPreferences(platinum: Bool) -> PreferencesStore {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.displayMode = .draw
        preferences.batteryPercentageStyle = .withReading
        preferences.menuBarIcon = .battery
        preferences.theme = platinum ? .platinum : .standard
        return preferences
    }
    private let settingsSize = CGSize(width: WattSpacing.settingsWidth, height: WattSpacing.settingsContentHeight)
    private let whatsNewSize = CGSize(width: 520, height: 360)

    func testRendersCommittedSiteScreenshots() throws {
        let reading = siteReading()
        let export = exportDirectory()
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        let surfaces = ["menu-bar", "panel", "settings"]
        let appearances = ["light", "dark"]
        let sourceNames = surfaces.flatMap { surface in
            appearances.flatMap { ["\(surface)-\($0)", "\(surface)-platinum-\($0)"] }
        }
        let splitNames = surfaces.flatMap { surface in appearances.map { "\(surface)-split-\($0)" } }
        let committedNames = sourceNames.filter { !$0.contains("-platinum-") } + splitNames
        var rendered: [String: Data] = [:]
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        for name in sourceNames + ["whats-new-light", "whats-new-dark"] {
            rendered[name] = try snapshot(named: name, reading: reading)
        }

        for (name, data) in rendered.sorted(by: { $0.key < $1.key }) {
            let url = export.appendingPathComponent(name + ".png")
            try data.write(to: url)
            let again = try snapshot(named: name, reading: reading)
            XCTAssertEqual(again, data, "\(name) did not render twice to the same PNG")
        }
        for surface in surfaces {
            for appearance in appearances {
                let standard = try XCTUnwrap(rendered["\(surface)-\(appearance)"])
                let platinum = try XCTUnwrap(rendered["\(surface)-platinum-\(appearance)"])
                let name = "\(surface)-split-\(appearance)"
                let split = try splitScreenshot(standard: standard, platinum: platinum,
                                                maximumHeight: surface == "settings" ? 680 : nil)
                try split.write(to: export.appendingPathComponent(name + ".png"))
                rendered[name] = split
            }
        }
        for name in ["whats-new-light", "whats-new-dark"] {
            let url = export.appendingPathComponent(name + ".png")
            let written = try Data(contentsOf: url)
            XCTAssertGreaterThan(written.count, 32, "\(name).png was not written for the site-screenshots artifact")
        }

        #if !SWIFT_PACKAGE
        let committed = committedDirectory()
        for name in committedNames {
            let url = committed.appendingPathComponent(name + ".png")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                          "Missing \(url.path). Copy \(export.path)/\(name).png here after the macOS render.")
            let stored = try Data(contentsOf: url)
            assertCommittedScreenshot(stored, matches: rendered[name], name: name, export: export)
        }
        #endif
    }

    private func whatsNewSample() -> WhatsNewView {
        WhatsNewView(
            version: "1.3.0",
            notes: "### Changes\n\n* Updates roll out gradually\n* What’s New appears once after you update",
            recordAppearance: FixtureCallbacks.ignore,
            onClose: FixtureCallbacks.ignore
        )
    }

    private func siteReading() -> PowerReading {
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let pair = ComponentEstimatePair(
            acquisitionID: UUID(uuidString: "8C3E0B2A-7A11-4D5E-9C10-6B2F4A8D11E0")!,
            startedAt: started,
            duration: 1,
            cpuWatts: 9.8,
            gpuWatts: 4.1,
            provenance: "site-screenshot"
        )
        return PowerReading(
            mode: .charging,
            watts: 42.1,
            battery: .init(batteryPercentage: 64, batteryState: .charging),
            telemetry: .init(components: pair.components, chargerWatts: 65, systemWatts: 22.9, componentEstimate: pair),
            observation: .init(detail: "full in about 38 min", timestamp: started, capabilities: .init(battery: .available, charger: .available, systemDraw: .available, components: .available), source: .fixture),
            charger: .init(adapterRatedWatts: 96, chargerConnector: .usbC)
        )
    }

    /// Second render for the stability check. Rebuilds the same fixture view.
    private func snapshot(named name: String, reading: PowerReading) throws -> Data {
        let scheme: ColorScheme = name.hasSuffix("dark") ? .dark : .light
        let appearance: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        let platinum = name.contains("-platinum-")
        if name.hasPrefix("menu-bar") {
            let preferences = screenshotPreferences(platinum: platinum)
            return try snapshot(MenuBarStatusLabel(reading: reading, preferences: preferences),
                                size: menuBarSize, scheme: scheme, appearance: appearance)
        }
        if name.hasPrefix("whats-new") {
            return try snapshot(whatsNewSample(), size: whatsNewSize, scheme: scheme, appearance: appearance)
        }
        if name.hasPrefix("panel") {
            return try snapshot(
                panel(reading: reading, platinum: platinum, scheme: scheme),
                size: panelSize(reading: reading, platinum: platinum, scheme: scheme),
                scheme: scheme, appearance: appearance
            )
        }
        let preferences = screenshotPreferences(platinum: platinum)
        let router = AppRouter(updateService: FakeUpdateService())
        router.settingsHelperSetup.unavailableReason = .installationRequired
        router.settingsHelperSetup.installHelper = { () async -> ServiceFailure? in nil }
        let tokens = platinum ? PlatinumTokens.resolve(accent: .blue, colorScheme: scheme, increaseContrast: false) : nil
        return try snapshot(
            SettingsRootView()
                .environmentObject(preferences)
                .environmentObject(router)
                .environmentObject(PowerReadingStore.preview)
                .environment(\.wattTheme, platinum ? .platinum : .standard)
                .environment(\.platinumTokens, tokens)
                .environment(\.wattPalette, tokens.map(WattPalette.platinum) ?? .standard),
            size: settingsSize, scheme: scheme, appearance: appearance
        )
    }

    private func snapshot<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, appearance: NSAppearance.Name) throws -> Data {
        let previous = NSApp.appearance
        NSApp.appearance = NSAppearance(named: appearance)
        defer { NSApp.appearance = previous }

        let root = view
            .environment(\.wattMotionSuppressed, true)
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US"))
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: appearance)
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true

        let window = ScreenshotCaptureWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = host.appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = window.contentView?.bounds ?? host.frame
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let pixelsWide = Int((size.width * scale).rounded())
        let pixelsHigh = Int((size.height * scale).rounded())
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw ScreenshotError("Could not allocate a bitmap")
        }
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw ScreenshotError("Could not build a graphics context")
        }
        host.displayIgnoringOpacity(host.bounds, in: context)
        window.orderOut(nil)
        let colors = distinctColors(in: bitmap)
        guard colors > 8 else {
            throw ScreenshotError("Render is blank at \(size) (\(colors) colors)")
        }
        guard let encoded = bitmap.representation(using: .png, properties: [:]) else {
            throw ScreenshotError("Could not encode PNG")
        }
        let png = canonicalPNG(encoded)
        XCTAssertEqual(pngSize(png), CGSize(width: pixelsWide, height: pixelsHigh))
        return png
    }

    /// Each real screenshot occupies exactly one half of the image. The panels
    /// have different intrinsic heights; use transparency below the shorter one
    /// rather than scaling controls or cutting through any reading. For Settings,
    /// show the matching menu bar section instead of the rest of its scroll view.
    private func splitScreenshot(standard: Data, platinum: Data, maximumHeight: Int?) throws -> Data {
        guard let left = NSBitmapImageRep(data: standard)?.cgImage,
              let right = NSBitmapImageRep(data: platinum)?.cgImage,
              left.width == right.width else {
            throw ScreenshotError("Theme screenshots must have equal widths")
        }
        let width = left.width * 2
        let height = min(maximumHeight ?? Int.max, max(left.height, right.height))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ScreenshotError("Could not allocate theme comparison")
        }
        context.interpolationQuality = .none
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(left, in: CGRect(x: 0, y: height - left.height, width: left.width, height: left.height))
        context.draw(right, in: CGRect(x: left.width, y: height - right.height, width: right.width, height: right.height))
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ScreenshotError("Could not encode theme comparison")
        }
        XCTAssertEqual(pngSize(png), CGSize(width: width, height: height))
        return canonicalPNG(png)
    }

    /// Exact bytes are required when the render is stable. macOS 27.2 draws the
    /// dark on-switch thumb either gray or white depending on whether the
    /// capture window became key, a difference of at most 32 levels on well
    /// under 1% of the pixels. A layout or copy change still fails.
    private func assertCommittedScreenshot(_ stored: Data, matches rendered: Data?, name: String, export: URL) {
        guard let rendered else {
            XCTFail("\(name) was not rendered")
            return
        }
        if stored == rendered { return }
        guard let left = NSBitmapImageRep(data: stored), let right = NSBitmapImageRep(data: rendered),
              left.pixelsWide == right.pixelsWide, left.pixelsHigh == right.pixelsHigh,
              let rawLeft = left.bitmapData, let rawRight = right.bitmapData,
              left.bitsPerPixel >= 24, right.bitsPerPixel >= 24 else {
            XCTFail("\(name).png does not match the SwiftUI render in \(export.path)")
            return
        }
        let bytesLeft = left.bitsPerPixel / 8
        let bytesRight = right.bitsPerPixel / 8
        var differing = 0
        var maxDelta = 0
        for y in 0..<left.pixelsHigh {
            for x in 0..<left.pixelsWide {
                let leftOffset = y * left.bytesPerRow + x * bytesLeft
                let rightOffset = y * right.bytesPerRow + x * bytesRight
                guard leftOffset + 2 < left.bytesPerRow * left.pixelsHigh,
                      rightOffset + 2 < right.bytesPerRow * right.pixelsHigh else { continue }
                let delta = max(abs(Int(rawLeft[leftOffset]) - Int(rawRight[rightOffset])),
                                abs(Int(rawLeft[leftOffset + 1]) - Int(rawRight[rightOffset + 1])),
                                abs(Int(rawLeft[leftOffset + 2]) - Int(rawRight[rightOffset + 2])))
                if delta == 0 { continue }
                differing += 1
                maxDelta = max(maxDelta, delta)
            }
        }
        let limit = (left.pixelsWide * left.pixelsHigh) / 100
        if maxDelta <= 32, differing <= limit { return }
        XCTFail("\(name).png does not match the SwiftUI render in \(export.path) (\(differing) pixels, max channel delta \(maxDelta))")
    }

    private func distinctColors(in bitmap: NSBitmapImageRep) -> Int {
        guard let raw = bitmap.bitmapData, bitmap.bitsPerPixel >= 24 else { return 0 }
        let bytesPerPixel = bitmap.bitsPerPixel / 8
        var seen = Set<UInt32>()
        var y = 0
        while y < bitmap.pixelsHigh {
            var x = 0
            while x < bitmap.pixelsWide {
                let offset = y * bitmap.bytesPerRow + x * bytesPerPixel
                if offset >= 0, offset + 2 < bitmap.bytesPerRow * bitmap.pixelsHigh {
                    let pixel = (UInt32(raw[offset]) << 16) | (UInt32(raw[offset + 1]) << 8) | UInt32(raw[offset + 2])
                    seen.insert(pixel)
                    if seen.count > 12 { return seen.count }
                }
                x += 4
            }
            y += 4
        }
        return seen.count
    }

    private func canonicalPNG(_ data: Data) -> Data {
        let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        guard data.starts(with: signature) else { return data }
        var output = signature
        let bytes = [UInt8](data)
        var index = 8
        while index + 12 <= bytes.count {
            let length = (Int(bytes[index]) << 24) | (Int(bytes[index + 1]) << 16)
                | (Int(bytes[index + 2]) << 8) | Int(bytes[index + 3])
            guard length >= 0, index + 12 + length <= bytes.count else { break }
            let type = Data(bytes[(index + 4)..<(index + 8)])
            let end = index + 12 + length
            if type == Data("IHDR".utf8) || type == Data("PLTE".utf8)
                || type == Data("IDAT".utf8) || type == Data("IEND".utf8) {
                output.append(contentsOf: bytes[index..<end])
            }
            if type == Data("IEND".utf8) { break }
            index = end
        }
        return output
    }

    private func pngSize(_ data: Data) -> CGSize? {
        guard data.count >= 24 else { return nil }
        let bytes = [UInt8](data)
        guard Data(bytes[0..<8]) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { return nil }
        let width = (Int(bytes[16]) << 24) | (Int(bytes[17]) << 16) | (Int(bytes[18]) << 8) | Int(bytes[19])
        let height = (Int(bytes[20]) << 24) | (Int(bytes[21]) << 16) | (Int(bytes[22]) << 8) | Int(bytes[23])
        return CGSize(width: width, height: height)
    }

    private func exportDirectory() -> URL {
        if let raw = ProcessInfo.processInfo.environment["WATT_SCREENSHOT_DIR"], !raw.isEmpty {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("site-screenshots", isDirectory: true)
    }

    private func committedDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/screenshots", isDirectory: true)
    }
}
