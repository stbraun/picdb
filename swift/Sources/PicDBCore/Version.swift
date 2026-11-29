import Foundation

// Version of the running app, from its Info.plist. Packaging fills that in
// from swift/Config/Version.xcconfig; see swift/Scripts/build_app.sh.
public enum PicDBVersion {
    /// Marketing version, or "dev" when run unbundled (`swift run`, tests).
    public static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// Build number, or nil when run unbundled.
    public static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }
}
