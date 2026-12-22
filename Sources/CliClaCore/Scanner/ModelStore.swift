import Darwin
import Foundation

/// Ollama and Hugging Face split a model into files named by checksum. Removing one breaks every model
/// that uses it, so such a store is recognized by its shape, wherever the user keeps it.
enum ModelStore {
    static func holdsBlobs(_ path: String) -> Bool {
        guard (path as NSString).lastPathComponent.lowercased() == "blobs" else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        return ["manifests", "snapshots"].contains { name in
            var st = stat()
            return lstat(parent + "/" + name, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR
        }
    }
}
