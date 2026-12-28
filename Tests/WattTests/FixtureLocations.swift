import Foundation

/// Fixed synthetic paths and URLs used in tests that must not depend on the current machine or network.
enum FixtureLocations {
    static let root = FileManager.default.urls(for: .libraryDirectory, in: .localDomainMask)[0].pathComponents[0]

    static let installedApp = path("Applications", "Watt.app")

    static let managedApp = path("Library", "Application Support", "Watt", "generations", "11111111-2222-4333-8444-555555555555-2", "Watt.app")

    static let temporaryDirectory = path("tmp")

    static let adaHome = path("Users", "ada")

    static let request = path("request.json")

    static let manifest = path("manifest.json")

    static let archive = path("release.tar")

    static let codeSign = path("usr", "bin", "codesign")

    static let powerMetrics = path("usr", "bin", "powermetrics")

    static let sleep = path("bin", "sleep")

    static let shell = path("bin", "sh")

    static let baseVariantSuffix = path("base")

    static func path(_ components: String...) -> String {
        path(components)
    }

    private static func path(_ components: [String]) -> String {
        root + components.joined(separator: root)
    }

    static var executableSearchPath: String {
        [path("usr", "bin"), path("bin"), path("usr", "sbin"), path("sbin")].joined(separator: ":")
    }

    static func url(scheme: String = "https", host: String, path components: [String] = [],
                    port: Int? = nil, credentials: (String, String)? = nil,
                    query: String? = nil, fragment: String? = nil) -> String {
        var url = URLComponents()
        url.scheme = scheme
        url.host = host
        if !components.isEmpty { url.path = path(components) }
        url.port = port
        url.user = credentials?.0
        url.password = credentials?.1
        url.percentEncodedQuery = query
        url.fragment = fragment
        guard let string = url.string else { preconditionFailure("Invalid fixture URL") }
        return string
    }
}
