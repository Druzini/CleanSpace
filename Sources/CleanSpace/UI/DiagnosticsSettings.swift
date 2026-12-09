import AppKit
import EventKit
import OSLog
import Security
import SwiftUI

/// Settings ▸ Diagnostics: what CleanSpace has changed, which permissions it
/// has, how it's signed, and its recent log, with a button to copy it all.
struct DiagnosticsSettings: View {
    @EnvironmentObject private var takeover: SystemTakeover
    @EnvironmentObject private var styles: StyleStore
    @State private var report = DiagnosticsReport()
    @State private var logLines: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                SettingsPaneHeader(pane: .diagnostics)
                Section("Takeover") {
                    row("Takeover", takeover.isEnabled ? "On" : "Off")
                    row("macOS settings changed", takeover.hasPendingBackup ? "Yes (backup saved)" : "No")
                    row("Crash watchdog", TakeoverWatchdog.isRunning ? "Running" : "Not running")
                    row("Active style", styles.active.name)
                }
                Section("Permissions") {
                    row("Calendar", report.calendar)
                    row("Reminders", report.reminders)
                    row("Accessibility (window layouts)", report.accessibility)
                }
                Section("Build") {
                    row("Version", report.version)
                    row("Architecture", report.architecture)
                    row("Signature", report.signature)
                    if report.isAdHoc {
                        Text("Ad-hoc builds get a new identity on every build, so macOS forgets permissions. Sign with a fixed identity: SIGN_ID=… scripts/build-app.sh")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Data folder").foregroundStyle(.secondary)
                        Spacer()
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([AppEnvironment.dataDirectory()])
                        }
                    }
                }
                Section("Recent log") {
                    ScrollView {
                        Text(logLines.isEmpty ? "No entries yet." : logLines.joined(separator: "\n"))
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Refresh") { refresh() }
                Spacer()
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(fullText(), forType: .string)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .onAppear { refresh() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).textSelection(.enabled) }
    }

    private func refresh() {
        report = DiagnosticsReport()
        logLines = DiagnosticsReport.recentLog(limit: 80)
    }

    private func fullText() -> String {
        var lines = [
            "CleanSpace \(report.version) (\(report.architecture))",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Signature: \(report.signature)",
            "Takeover: \(takeover.isEnabled), backup pending: \(takeover.hasPendingBackup), watchdog: \(TakeoverWatchdog.isRunning)",
            "Style: \(styles.activeID)",
            "Calendar: \(report.calendar), Reminders: \(report.reminders), Accessibility: \(report.accessibility)",
            "", "Log:",
        ]
        lines += logLines
        return lines.joined(separator: "\n")
    }
}

struct DiagnosticsReport {
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    var calendar = Self.describe(EKEventStore.authorizationStatus(for: .event))
    var reminders = Self.describe(EKEventStore.authorizationStatus(for: .reminder))
    var accessibility = AXIsProcessTrusted() ? "Granted" : "Not granted"
    var architecture: String = {
        #if arch(arm64)
        "Apple Silicon (arm64)"
        #else
        "Intel (x86_64)"
        #endif
    }()
    var signature: String
    var isAdHoc: Bool

    init() {
        (signature, isAdHoc) = Self.signingInfo()
    }

    private static func describe(_ status: EKAuthorizationStatus) -> String {
        switch status {
        case .fullAccess, .authorized: "Granted"
        case .writeOnly: "Write only"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    /// Reads this process's own code signature.
    static func signingInfo() -> (String, Bool) {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return ("Unsigned", true) }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return ("Unknown", true) }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return ("Unsigned", true) }
        let flags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let adHoc = flags & 0x2 != 0      // kSecCodeSignatureAdhoc
        if adHoc { return ("Ad-hoc", true) }
        if let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first {
            var name: CFString?
            SecCertificateCopyCommonName(leaf, &name)
            return ((name as String?) ?? "Signed", false)
        }
        return ("Signed", false)
    }

    /// This process's recent log entries (needs no special permission).
    static func recentLog(limit: Int) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier) else { return [] }
        let since = store.position(date: Date().addingTimeInterval(-3600))
        let predicate = NSPredicate(format: "subsystem == %@", Log.subsystem)
        guard let entries = try? store.getEntries(at: since, matching: predicate) else { return [] }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.map {
            "\(formatter.string(from: $0.date)) [\($0.category)] \($0.composedMessage)"
        }
        return Array(lines.suffix(limit))
    }
}
