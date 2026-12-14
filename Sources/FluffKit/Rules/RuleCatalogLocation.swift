import Foundation

/// Where the bundled rule files live.
///
/// The catalog is a directory of JSON files, so a binary on its own does not carry it. The app
/// holds it in its resources, a build holds it next to the products, and an installed `fluff`
/// finds it next to itself, in `share/fluff/rules` of its prefix, or in an installed Fluff
/// app. Nothing here uses SwiftPM's `Bundle.module`, which stops the process when the resource
/// bundle is not where the build left it.
public enum RuleCatalogLocation {
    /// Directory name of the resource bundle SwiftPM and Xcode build for this package.
    public static let resourceBundleName = "Fluff_FluffKit.bundle"
    /// The app bundle looked for in the application folders.
    public static let appBundleName = "Fluff.app"

    /// The `rules` directory shipped with this build or installation, one JSON file per rule.
    /// Nil when none of the known places holds one.
    public static var bundledRulesDirectory: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return rulesDirectory(
            executable: Bundle.main.executableURL,
            image: imageURL,
            bundles: [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks,
            applicationFolders: [
                URL(fileURLWithPath: "/Applications", isDirectory: true),
                home.appendingPathComponent("Applications", isDirectory: true),
            ]
        )
    }

    /// The first existing rules directory among `candidates(...)`.
    static func rulesDirectory(
        executable: URL?, image: URL? = nil, bundles: [Bundle], applicationFolders: [URL]
    ) -> URL? {
        var bundleLocations = bundles.flatMap { bundle -> [URL] in
            // The resource bundle sits in an app's resources, or next to a test bundle or framework.
            [bundle.resourceURL, bundle.bundleURL, bundle.bundleURL.deletingLastPathComponent()].compactMap { $0 }
        }
        if let image {
            // The binary this code is linked into: the CLI, the app, or a test bundle whose
            // products directory is a few levels up (`X.xctest/Contents/MacOS/X`).
            var directory = image.resolvingSymlinksInPath().deletingLastPathComponent()
            for _ in 0..<4 {
                bundleLocations.append(directory)
                directory = directory.deletingLastPathComponent()
            }
        }
        return candidates(executable: executable, bundleLocations: bundleLocations, applicationFolders: applicationFolders)
            .first(where: isDirectory)
    }

    /// Every place a rules directory may be, most specific first:
    ///
    /// 1. next to the executable, in the resource bundle (a build directory, or a copy of it)
    /// 2. `../share/fluff/rules` from the executable (`make install`, a package manager prefix)
    /// 3. the resources of the app bundle the executable is inside of
    /// 4. the resource bundle in or next to a loaded bundle or the binary this code is in (the app, a test run)
    /// 5. an installed Fluff app in one of `applicationFolders`
    ///
    /// Symlinks to the executable are resolved first, so a linked binary finds the files of
    /// the place it really lives in.
    static func candidates(executable: URL?, bundleLocations: [URL], applicationFolders: [URL]) -> [URL] {
        var result: [URL] = []
        if let executable {
            let directory = executable.resolvingSymlinksInPath().deletingLastPathComponent()
            result += inResourceBundle(at: directory)
            result.append(
                directory.deletingLastPathComponent()
                    .appendingPathComponent("share/fluff/rules", isDirectory: true))
            result += inResourceBundle(
                at: directory.deletingLastPathComponent().appendingPathComponent("Resources", isDirectory: true))
        }
        for location in bundleLocations {
            result += inResourceBundle(at: location)
        }
        for folder in applicationFolders {
            let resources = folder.appendingPathComponent(appBundleName, isDirectory: true)
                .appendingPathComponent("Contents/Resources", isDirectory: true)
            result += inResourceBundle(at: resources)
        }
        return result
    }

    /// The file that holds this code, as the dynamic loader knows it.
    private static var imageURL: URL? {
        var info = Dl_info()
        guard dladdr(#dsohandle, &info) != 0, let name = info.dli_fname else { return nil }
        return URL(fileURLWithPath: String(cString: name))
    }

    /// The two layouts of the resource bundle: flat as SwiftPM builds it, and with
    /// `Contents/Resources` as Xcode builds it.
    private static func inResourceBundle(at container: URL) -> [URL] {
        let bundle = container.appendingPathComponent(resourceBundleName, isDirectory: true)
        return [
            bundle.appendingPathComponent("rules", isDirectory: true),
            bundle.appendingPathComponent("Contents/Resources/rules", isDirectory: true),
        ]
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
