import Foundation
import MirroringCore

/// Queries launchable Android applications using pinned `scrcpy-server list_apps=true`
/// without requiring third-party apps on Android.
public enum AndroidAppService {
    public static func listLaunchableApps(
        serial: String,
        serverJarPath: String,
        adb: ADBManager = .shared
    ) async throws -> [AndroidAppEntry] {
        let validSerial = try PathValidator.validateADBSerial(serial)
        try await adb.push(serial: validSerial, localPath: serverJarPath, remotePath: "/data/local/tmp/scrcpy-server.jar", timeoutSeconds: 15)

        let res = try await adb.shell(
            serial: validSerial,
            arguments: [
                "CLASSPATH=/data/local/tmp/scrcpy-server.jar",
                "app_process",
                "/",
                "com.genymobile.scrcpy.Server",
                "5.0.1",
                "list_apps=true",
                "cleanup=false",
            ],
            timeoutSeconds: 20
        )
        return parseAppListOutput(res.stdout + "\n" + res.stderr)
    }

    /// Parses `LogUtils.buildAppListMessage` format from scrcpy v5.0.1:
    /// ` * Settings                       com.android.settings`
    /// ` - WhatsApp                       com.whatsapp`
    public static func parseAppListOutput(_ output: String) -> [AndroidAppEntry] {
        var apps: [AndroidAppEntry] = []
        var inList = false
        var pendingName: String?
        var pendingSystem = false

        for rawLine in output.components(separatedBy: .newlines) {
            if rawLine.contains("List of apps:") {
                inList = true
                continue
            }
            guard inList else { continue }

            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if rawLine.hasPrefix(" * ") || rawLine.hasPrefix(" - ") {
                let isSystem = rawLine.hasPrefix(" * ")
                let body = String(rawLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if let lastSpaceRange = body.range(of: "  ", options: .backwards) {
                    let name = String(body[..<lastSpaceRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let pkg = String(body[lastSpaceRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if PathValidator.isValidPackageName(pkg) {
                        apps.append(AndroidAppEntry(packageName: pkg, appName: name, isSystem: isSystem))
                        pendingName = nil
                        continue
                    }
                }
                pendingName = body
                pendingSystem = isSystem
            } else if let name = pendingName {
                let pkg = trimmed
                if PathValidator.isValidPackageName(pkg) {
                    apps.append(AndroidAppEntry(packageName: pkg, appName: name, isSystem: pendingSystem))
                }
                pendingName = nil
            }
        }
        return apps
    }
}
