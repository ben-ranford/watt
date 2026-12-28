import AppKit

/// External addresses published by Watt and its carbon data providers.
enum AppLinks {
    static func httpsURL(host: String, path: [String]) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        guard let url = components.url else { preconditionFailure("Invalid configured product URL") }
        return path.reduce(url) { $0.appendingPathComponent($1) }
    }
    static let githubSponsors = httpsURL(host: "github.com", path: ["sponsors", "ben-ranford"])
    static let githubReleases = httpsURL(host: "github.com", path: ["ben-ranford", "watt", "releases"])
    static let neso = httpsURL(host: "api.carbonintensity.org.uk", path: [""])
    static let aemoIntensityIndex = httpsURL(host: "www.aemo.com.au", path: ["energy-systems", "electricity", "national-electricity-market-nem", "market-operations", "settlements-and-payments", "settlements", "carbon-dioxide-equivalent-intensity-index"])
    static let openElectricity = httpsURL(host: "openelectricity.org.au", path: [""])
    static let ccByNC = httpsURL(host: "creativecommons.org", path: ["licenses", "by-nc", "4.0", ""])
    static let communityLicense = httpsURL(host: "platform.openelectricity.org.au", path: ["license"])
    static let communityTerms = httpsURL(host: "platform.openelectricity.org.au", path: ["terms"])
    static let aemoCSV = httpsURL(host: "www.nemweb.com.au", path: ["Reports", "Current", "CDEII", "CO2EII_SUMMARY_RESULTS.CSV"])
    static let openElectricityNetwork = httpsURL(host: "api.openelectricity.org.au", path: ["v4", "data", "network", "NEM"])
}

/// Standard About panel. The status-item menu’s About Watt? action presents this.
@MainActor
enum AboutPanel {
    static let sponsorTitle = "Sponsor"
    static let whatsNewTitle = "What’s New"
    /// Not an https URL. The about panel handles it inside the app.
    static let whatsNewLink: URL = {
        guard let url = URL(string: "watt:whats-new") else {
            preconditionFailure("What’s New URL is invalid")
        }
        return url
    }()
    /// Set by the app so the credit can open the signed notes for this version.
    static var presentWhatsNew: () -> Void = OptionalCallback.ignore

    static func show() {
        if WattThemeCenter.theme == .platinum {
            PlatinumAboutWindow.show()
            return
        }
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .credits: credits()
        ])
        attachSponsorLinkHandler()
        Task { @MainActor in
            attachSponsorLinkHandler()
        }
    }

    /// Centered Sponsor credit. The about panel draws it under the version.
    static func credits() -> NSAttributedString {
        let text = NSMutableAttributedString()
        appendCredit(whatsNewTitle, link: whatsNewLink, to: text)
        text.append(NSAttributedString(string: "\n"))
        appendCredit(sponsorTitle, link: AppLinks.githubSponsors, to: text)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        return text
    }

    private static func appendCredit(_ title: String, link: URL, to text: NSMutableAttributedString) {
        let start = text.length
        text.append(NSAttributedString(string: title))
        let range = NSRange(location: start, length: (title as NSString).length)
        text.addAttribute(.link, value: link, range: range)
        text.addAttribute(.font, value: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), range: range)
        text.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        text.addAttribute(.underlineStyle, value: NSNumber(value: NSUnderlineStyle.single.rawValue), range: range)
    }

    /// Opens the sponsors page when the credit’s link is the configured URL.
    @discardableResult
    static func handleLinkClick(_ link: Any) -> Bool {
        handleLinkClick(link, open: { NSWorkspace.shared.open($0) })
    }

    @discardableResult
    static func handleLinkClick(_ link: Any, open: @MainActor (URL) -> Bool) -> Bool {
        guard let url = url(from: link) else { return false }
        if url.absoluteString == whatsNewLink.absoluteString {
            presentWhatsNew()
            return true
        }
        guard url.absoluteString == AppLinks.githubSponsors.absoluteString else { return false }
        return open(AppLinks.githubSponsors)
    }

    static func sponsorTextView() -> NSTextView? {
        for window in NSApplication.shared.windows {
            if let match = textView(in: window.contentView, containing: sponsorTitle) {
                return match
            }
        }
        return nil
    }

    static func dismiss() {
        if let window = sponsorTextView()?.window {
            window.close()
            return
        }
        for window in NSApplication.shared.windows where window.title.localizedCaseInsensitiveContains("About") {
            window.close()
        }
    }

    private static let linkHandler = AboutSponsorLinkHandler()

    private static func attachSponsorLinkHandler() {
        sponsorTextView()?.delegate = linkHandler
    }

    private static func url(from link: Any) -> URL? {
        if let url = link as? URL { return url }
        if let string = link as? String { return URL(string: string) }
        return nil
    }

    private static func textView(in view: NSView?, containing needle: String) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView, textView.string.contains(needle) {
            return textView
        }
        if let scroll = view as? NSScrollView, let document = scroll.documentView,
           let match = textView(in: document, containing: needle) {
            return match
        }
        for subview in view.subviews {
            if let match = textView(in: subview, containing: needle) { return match }
        }
        return nil
    }
}

@MainActor
private final class AboutSponsorLinkHandler: NSObject, NSTextViewDelegate {
    func textView(_ _: NSTextView, clickedOnLink link: Any, at _: Int) -> Bool {
        AboutPanel.handleLinkClick(link)
    }
}
