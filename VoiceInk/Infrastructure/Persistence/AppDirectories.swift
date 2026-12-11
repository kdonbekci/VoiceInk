import Foundation

enum AppDirectories {
    private static let applicationSupport =
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support", isDirectory: true)

    // Model downloads, shared by every build.
    static let downloads = applicationSupport.appendingPathComponent("com.prakashjoshipax.VoiceInk", isDirectory: true)

    // Separate in Debug so dev schema changes never reach release data.
    static let data: URL = {
        #if DEBUG
            return applicationSupport.appendingPathComponent("com.prakashjoshipax.VoiceInk.dev", isDirectory: true)
        #elseif LOCAL_BUILD
            // Fork: own data folder, named by fork/Fork.xcconfig's bundle ID; models in `downloads` stay shared.
            return applicationSupport.appendingPathComponent(
                Bundle.main.bundleIdentifier ?? "design.wiggle.VoiceInk", isDirectory: true)
        #else
            return downloads
        #endif
    }()

    static let recordings = data.appendingPathComponent("Recordings", isDirectory: true)
}
