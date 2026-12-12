import AppKit
import Combine
import CoreLocation
import EventKit
import SwiftUI

/// Everything macOS asks the user about for CleanSpace, in one place: the setup
/// shows what the chosen widgets need, Settings shows all of it.
enum Permission: String, CaseIterable, Identifiable {
    case calendar, reminders, location, accessibility
    var id: String { rawValue }

    enum Status { case granted, notAsked, denied }

    var title: String {
        switch self {
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        case .location: "Location"
        case .accessibility: "Accessibility"
        }
    }

    var reason: String {
        switch self {
        case .calendar: "Shows your next events on the desktop."
        case .reminders: "Shows your reminders and checks them off."
        case .location: "Weather for where you are, not your time zone's city."
        case .accessibility: "Keeps windows above the Dock, shows app menus beside it and restores window layouts."
        }
    }

    var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .location: "location.fill"
        case .accessibility: "accessibility"
        }
    }

    /// What a desktop with these widgets needs. The Dock needs Accessibility for windows.
    static func needed(for widgets: [WidgetKind], replacesDock: Bool) -> [Permission] {
        allCases.filter { p in
            switch p {
            case .calendar: widgets.contains(.calendar)
            case .reminders: widgets.contains(.reminders)
            case .location: widgets.contains(.weather)
            case .accessibility: replacesDock || widgets.contains(.workspaces)
            }
        }
    }
}

@MainActor
final class PermissionCenter: ObservableObject {
    static let shared = PermissionCenter()
    @Published private(set) var statuses: [Permission: Permission.Status] = [:]

    func status(_ p: Permission) -> Permission.Status { statuses[p] ?? .notAsked }

    func refresh() {
        EventService.shared.refreshStatus()
        func events(_ s: EKAuthorizationStatus) -> Permission.Status {
            s == .fullAccess ? .granted : s == .notDetermined ? .notAsked : .denied
        }
        let location = LocationProvider.shared
        let next: [Permission: Permission.Status] = [
            .calendar: events(EventService.shared.calendarAccess),
            .reminders: events(EventService.shared.reminderAccess),
            .location: location.isAuthorized ? .granted : location.canAsk ? .notAsked : .denied,
            // macOS doesn't say whether it was asked; either way the button opens the right place.
            .accessibility: AXIsProcessTrusted() ? .granted : .notAsked,
        ]
        if next != statuses { statuses = next }
    }

    func request(_ p: Permission) {
        switch p {
        case .calendar where status(p) == .denied: EventService.openPrivacySettings("Privacy_Calendars")
        case .reminders where status(p) == .denied: EventService.openPrivacySettings("Privacy_Reminders")
        case .calendar: Task { await EventService.shared.requestCalendar(); refresh() }
        case .reminders: Task { await EventService.shared.requestReminders(); refresh() }
        case .location: LocationProvider.shared.requestAccess()
        case .accessibility: WindowManager.requestAccess()
        }
    }
}

/// The list itself, kept up to date while it's on screen (macOS sends no notice).
struct PermissionList: View {
    let permissions: [Permission]
    @ObservedObject private var center = PermissionCenter.shared

    var body: some View {
        ForEach(permissions) { p in
            let status = center.status(p)
            HStack(spacing: 12) {
                Image(systemName: p.symbol).font(.system(size: 15)).frame(width: 24).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.title)
                    Text(p.reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if status == .granted {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green).labelStyle(.titleAndIcon)
                } else {
                    Button(status == .denied ? "Open Settings…" : "Allow…") { center.request(p) }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .task {
            while !Task.isCancelled {
                center.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

struct PermissionsSettings: View {
    var body: some View {
        Form {
            SettingsPaneHeader(pane: .permissions)
            Section {
                PermissionList(permissions: Permission.allCases)
            } footer: {
                Text("Music controls ask for themselves the first time Spotify or Music plays. Gmail, Tasks and Drive come with your Google Account.")
            }
        }
        .formStyle(.grouped)
    }
}
