import Darwin

/// Reading a file or a folder that exists only in iCloud downloads it. A disk cleaner must not fill the disk,
/// so for this process macOS refuses such reads and scanners count them as unavailable.
public enum CloudPolicy {
    @discardableResult
    public static func keepFilesInCloud() -> Bool {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
    }
}
