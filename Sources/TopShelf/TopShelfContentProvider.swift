import TVServices

/// Use the bundled artwork until the host and extension are verified to share
/// the current Apple TV user's publication scope.
final class TopShelfContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        completionHandler(nil)
    }
}
