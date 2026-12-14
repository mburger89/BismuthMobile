import BismuthMobileKit
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var notifications = "Checking…"
    @State private var notificationsDenied = false
    @State private var confirmUnpair = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Paired Mac") {
                    LabeledContent("Name", value: app.credentials.load()?.macName ?? "None")
                    LabeledContent("Status", value: status)
                }
                Section("Notifications") {
                    LabeledContent("Permission", value: notifications)
                    if let failure = app.pushRegistrationError {
                        LabeledContent("Push") { Text("Registration failed: \(failure)").foregroundStyle(.red) }
                    }
                    if notificationsDenied {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
                Section {
                    Button("Unpair", role: .destructive) { confirmUnpair = true }
                } footer: {
                    Text("Tells your Mac to forget this iPhone, then clears the chats saved on it. If your Mac can't be reached, remove the iPhone in Bismuth's Phone settings on your Mac.")
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .prominentAction) { Button("Done", role: .confirm) { dismiss() } } }
            .confirmationDialog("Unpair from your Mac?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) {
                    Task {
                        do { try await app.unpair() } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .task { await loadNotificationStatus() }
        }
    }

    private var status: String {
        switch app.connection.state {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .unreachable: "Can't reach your Mac"
        case .notPaired: "Not paired"
        case .updateNeeded: "Update needed"
        }
    }

    private func loadNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notifications = "Allowed"
        case .denied: notifications = "Off"; notificationsDenied = true
        case .notDetermined: notifications = "Not asked yet"
        @unknown default: notifications = "Unknown"
        }
    }
}
