import AppKit
import CliClaCore

enum FinderTarget: Equatable {
    case folder(String), app(String), file(String)

    static func parse(_ urls: [URL]) -> Self? {
        guard urls.count == 1, let url = urls.first, url.isFileURL,
              (url.host ?? "").isEmpty || url.host == "localhost",
              url.query == nil, url.fragment == nil,
              url.path.utf8.elementsEqual(url.standardizedFileURL.path.utf8),
              let ptr = realpath(url.path, nil) else { return nil }
        defer { free(ptr) }
        let path = url.path
        guard String(cString: ptr).utf8.elementsEqual(path.utf8),
              (try? url.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey])).map({
                  $0.volumeIsLocal == true
              }) == true else { return nil }
        let home = NSHomeDirectory()
        if url.pathExtension.lowercased() == "app", (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            guard ["/Applications", home + "/Applications"].contains(url.deletingLastPathComponent().path),
                  !url.lastPathComponent.hasPrefix(".") else { return nil }
            return .app(path)
        }
        guard path.hasPrefix(home + "/") else { return nil }
        let parts = path.dropFirst(home.count + 1).split(separator: "/")
        guard !parts.isEmpty, parts.first?.lowercased() != "library",
              !parts.contains(where: { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".app") }),
              (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == false else { return nil }
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        if st.st_mode & S_IFMT == S_IFREG { return .file(path) }
        guard st.st_mode & S_IFMT == S_IFDIR else { return nil }
        return .folder(path)
    }
}

@MainActor
final class CliClaDelegate: NSObject, NSApplicationDelegate {
    let vm = CleanerViewModel()
    var reopen: (() -> Void)?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake(_:)),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func didWake(_ notification: Notification) {
        guard CacheSchedule.current.due else { return }
        Task { await vm.tickSchedule() }
    }

    @objc func inspectInCliCla(_ board: NSPasteboard, userData: String?,
                               error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        var urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty, let names = board.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] {
            urls = names.map { URL(fileURLWithPath: $0) }
        }
        if !inspect(urls) {
            error.pointee = L10n.t("Выберите локальный файл или папку домашнего каталога или приложение из Applications. Дождитесь завершения текущей операции.", "Select one local file, home folder or an app in Applications. Wait for any current operation to finish.", lang: vm.language) as NSString
        }
    }

    func inspect(_ urls: [URL]) -> Bool {
        guard !vm.isCleaning, vm.fileQuestion == nil, vm.pendingCleanup == nil, !vm.isScanningApps, !vm.isScanningSpaceLens,
              let target = FinderTarget.parse(urls) else { return false }
        reopen?()
        NSApp.activate(ignoringOtherApps: true)
        switch target {
        case .file(let path): vm.explainFile(path)
        case .app(let path):
            vm.requestedAppPath = path
            vm.selectedSection = .uninstaller
        case .folder(let path):
            vm.spaceLensEntries = []
            vm.spaceLensPath = path
            vm.selectedSection = .spaceLens
            Task { await vm.inspectSpaceLens(path: path) }
        }
        return true
    }
}
