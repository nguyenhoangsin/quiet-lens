import Foundation

enum AppBuildInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }

    static var buildID: String {
        Bundle.main.infoDictionary?["QuietLensBuildID"] as? String ?? "development"
    }
}
