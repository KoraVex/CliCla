import Darwin
import Foundation

/// The space Apple Intelligence models take. macOS records every downloaded part with its size,
/// so nothing inside the protected folder has to be opened. Information only: CliCla never removes them.
enum AppleModels {
    private static let types = ["FM.GenerativeModels", "FM.Visual", "FM.CodeLM",
                                "Photos.MagicCleanup", "Photos.SpatialPhotosRelive"]

    static func installedBytes(root: String = "/System/Library/AssetsV2") -> Int64? {
        let records = root + "/persisted/AutoAssetDescriptors"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: records) else { return nil }
        var sizes: [String: Int64] = [:]
        for type in types.map({ "com.apple.MobileAsset.UAF." + $0 }) {
            let folder = root + "/" + type.replacingOccurrences(of: ".", with: "_") + "/purpose_auto/"
            for name in names where name.hasPrefix("AutoAssetDescriptors_Entry_\(type)_") {
                guard let data = FileManager.default.contents(atPath: records + "/" + name),
                      let part = Part.read(data) else { continue }
                var st = stat()
                // A record can outlive its files.
                if lstat(folder + part.id + ".asset", &st) == 0 { sizes[part.id] = part.bytes }
            }
        }
        let total = sizes.values.reduce(Int64(0)) { $0.addingReportingOverflow($1).partialValue }
        return total > 0 ? total : nil
    }

    /// Stands in for Apple's private class and reads two fields of it.
    @objc(CliClaAppleModelPart) final class Part: NSObject, NSCoding {
        let id: String
        let bytes: Int64

        init(id: String, bytes: Int64) { self.id = id; self.bytes = bytes }

        init?(coder: NSCoder) {
            guard let id = coder.decodeObject(forKey: "assetID") as? String,
                  !id.isEmpty, id.allSatisfy(\.isHexDigit) else { return nil }
            self.id = id
            bytes = max(0, coder.decodeInt64(forKey: "downloadedFilesystemBytes"))
        }

        func encode(with coder: NSCoder) {
            coder.encode(id, forKey: "assetID")
            coder.encode(bytes, forKey: "downloadedFilesystemBytes")
        }

        static func read(_ data: Data) -> Part? {
            guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let fields = plist["SUCorePersistedStatePolicySecureCodedObjectsFields"] as? [String: Any],
                  let archive = fields["assetDescriptor"] as? Data,
                  let reader = try? NSKeyedUnarchiver(forReadingFrom: archive) else { return nil }
            reader.requiresSecureCoding = false
            reader.decodingFailurePolicy = .setErrorAndReturn
            reader.setClass(Part.self, forClassName: "MADAutoAssetDescriptor")
            defer { reader.finishDecoding() }
            return reader.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? Part
        }
    }
}
