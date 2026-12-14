import Foundation

/// What to tell the user when the Trash refused an item.
public enum TrashFailure {
    /// macOS refused for lack of permission. It protects some folders, such as the containers
    /// of other apps, from every app that does not have Full Disk Access.
    public static let permissionDenied =
        "macOS did not allow it. Fluff needs Full Disk Access for this. If it is already on, remove Fluff from that list and add it again: the grant does not carry over to a new version"
    public static let other = "could not be moved to the Trash"

    public static func message(for error: any Error) -> String {
        isPermissionDenied(error as NSError) ? permissionDenied : other
    }

    static func isPermissionDenied(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain,
            error.code == NSFileWriteNoPermissionError || error.code == NSFileReadNoPermissionError
        {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(EPERM) || error.code == Int(EACCES) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isPermissionDenied(underlying) }
        return false
    }
}
