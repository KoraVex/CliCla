import AppKit
import CliClaCore
import Foundation

// MARK: - Uninstaller
extension CleanerViewModel {
    public func scanInstalledApps() async {
        guard !isScanningApps else { return }
        isScanningApps = true
        let uninstallerRef = self.uninstaller
        if let apps = await manual(.apps, { uninstallerRef.discoverInstalledApps(token: $0) }) { installedApps = apps }
        self.isScanningApps = false
    }

    public func uninstallApp(_ app: InstalledAppRecord, including paths: Set<String> = []) async {
        guard !app.protected, !isCleaning else { return }
        isCleaning = true
        guard !app.isRunning, NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId).isEmpty else {
            isCleaning = false
            errorBanner = L10n.t("Закройте программу и повторите поиск.", "Quit the app and scan again.", lang: language)
            return
        }
        // macOS asks for the administrator password only in Finder. Here such an app keeps its bundle and loses the chosen files.
        let withBundle = !app.needsAdministrator
        let uninstallFindings = uninstaller.buildUninstallFindings(for: app, includeAppBundle: withBundle)
            .filter { $0.path == app.appPath || paths.contains($0.path) }
        guard !uninstallFindings.isEmpty, uninstallFindings.count == paths.count + (withBundle ? 1 : 0),
              !withBundle || uninstallFindings.first?.path == app.appPath else {
            isCleaning = false
            return
        }
        var results = [CleanupItemResult]()
        for target in uninstallFindings {
            guard NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId).isEmpty else { break }
            let step = await orchestrator.executor.execute(findings: [target], dryRun: false)
            results += step
            if step.first?.succeeded != true { break }
        }
        self.lastCleanupResults = results
        self.auditHistory = await orchestrator.auditLogger.readHistory(limit: 200)
        if results.count == uninstallFindings.count && results.allSatisfy(\.succeeded) {
            if withBundle { installedApps.removeAll { $0.id == app.id } } else { await scanInstalledApps() }
            statusMessage = withBundle
                ? L10n.t("Приложение \(app.name) и выбранные объекты перенесены в Корзину.", "\(app.name) and the selected items were moved to the Trash.", lang: language)
                : L10n.t("Выбранные файлы \(app.name) перенесены в Корзину.", "The selected files of \(app.name) were moved to the Trash.", lang: language)
        } else {
            if withBundle, results.first?.succeeded == true { installedApps.removeAll { $0.id == app.id } }
            if errorBanner == nil {
                errorBanner = L10n.t("Операция прервана. Проверьте журнал и обновите список.", "Operation interrupted. Check the log and refresh.", lang: language)
            }

        }
        isCleaning = false
    }
}
