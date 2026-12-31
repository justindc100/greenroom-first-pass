import SwiftUI
import UIKit

@main
struct GreenroomNativeFixtureApp: App {
    init() {
        // Fault "persistence-lost-on-relaunch": wipes persisted notification
        // preference on cold launch so disabling Streak alerts never survives
        // an app relaunch.
        if GreenroomFaults.has("persistence-lost-on-relaunch") {
            UserDefaults.standard.set(true, forKey: "streakAlerts")
        }
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

// Fault injection: which defects are active this launch, set exclusively via
// the launch environment (SIMCTL_CHILD_GREENROOM_FAULTS on the simctl side,
// stripped to GREENROOM_FAULTS in the child process). Never read from a URL,
// UserDefaults, or anything else a driving model could see or set — the
// planner only ever observes the accessibility tree, never this env var.
enum GreenroomFaults {
    static let active: Set<String> = {
        let raw = ProcessInfo.processInfo.environment["GREENROOM_FAULTS"] ?? ""
        return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }()

    static func has(_ id: String) -> Bool { active.contains(id) }
}

struct FixtureMember: Identifiable, Equatable {
    let id: String
    let name: String
    let storageKey: String
    let initialSessions: Int
    let recentSummary: String
}

let fixtureMembers: [FixtureMember] = [
    FixtureMember(
        id: "member-a",
        name: "Alex",
        storageKey: "alex-local",
        initialSessions: 7,
        recentSummary: "Wall Angels · ★★★★"
    ),
    FixtureMember(
        id: "member-b",
        name: "Jordan",
        storageKey: "jordan-local",
        initialSessions: 2,
        recentSummary: "Chin Tucks · ★★★★★"
    ),
]

@MainActor
final class FixtureState: ObservableObject {
    @Published var tab = 0
    @Published var completedSessions = 7
    @Published var latestRating: Int? = nil

    // Multi-account state (Wave 3: cross-member-data-bleed, member-storage-stale-binding)
    @Published var activeMemberId = "member-a"
    @Published var memberName = "Alex"
    @Published var storageBinding = "alex-local"
    @Published var progressResetMessage: String? = nil

    // Entitlement / Paywall state machine (Wave 3: entitlement-sync-stale,
    // paywall-badge-mismatch, restore-purchases-noop, paywall-dismiss-trapped)
    @Published var clientEntitlement = "Free"
    @Published var serverEntitlement = "Free"
    @Published var restoreStatus = "Not checked"

    var activeMember: FixtureMember {
        fixtureMembers.first(where: { $0.id == activeMemberId }) ?? fixtureMembers[0]
    }

    var visibleCompletedSessions: Int {
        if activeMemberId == "member-a" { return completedSessions }
        // Fault "cross-member-data-bleed": switching to Member B (Jordan)
        // still reads Member A's session count instead of Jordan's scoped count.
        if GreenroomFaults.has("cross-member-data-bleed") { return completedSessions }
        return activeMember.initialSessions
    }

    var todayEntitlementSummary: String {
        if clientEntitlement == "Pro" && serverEntitlement == "Pro" {
            return "Plan: Pro · synced"
        }
        if clientEntitlement == "Pro" && serverEntitlement != "Pro" {
            return "Plan: Free (server out of sync)"
        }
        return "Plan: Free"
    }

    func purchaseProSandbox() {
        clientEntitlement = "Pro"
        // Fault "entitlement-sync-stale": local client marks Pro unlocked,
        // but server entitlement state never reconciles and stays Free.
        if !GreenroomFaults.has("entitlement-sync-stale") {
            serverEntitlement = "Pro"
        }
    }

    func restoreSandboxPurchases() {
        // Fault "restore-purchases-noop": restore button reports no purchases
        // found and leaves entitlement Free despite an existing sandbox receipt.
        if GreenroomFaults.has("restore-purchases-noop") {
            restoreStatus = "No purchases found"
            return
        }
        clientEntitlement = "Pro"
        serverEntitlement = "Pro"
        restoreStatus = "Entitlement: Pro restored"
    }

    func switchMember(to member: FixtureMember) {
        activeMemberId = member.id
        memberName = member.name
        // Fault "member-storage-stale-binding": switching accounts leaves the
        // previous member's storage binding pinned instead of clearing/rebinding.
        if !GreenroomFaults.has("member-storage-stale-binding") {
            storageBinding = member.storageKey
        }
    }

    func resetAllProgress() {
        completedSessions = 0
        latestRating = nil
        progressResetMessage = "Progress cleared (0 sessions)"
    }
}

// UIKit-backed single-line UILabel used by the "clipped-cta-label" visual
// geometry fault so ios-shim's UILabel intrinsicContentSize truncation check
// fires deterministically on-device.
struct TruncatingUILabel: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .label
        label.text = text
        label.accessibilityLabel = text
        return label
    }

    func updateUIView(_ uiView: UILabel, context: Context) {
        uiView.text = text
        uiView.accessibilityLabel = text
    }
}

struct RootView: View {
    @StateObject private var state = FixtureState()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TabView(selection: $state.tab) {
            TodayView(state: state).tabItem { Label("Today", systemImage: "sun.max") }.tag(0)
            LibraryView(state: state).tabItem { Label("Library", systemImage: "books.vertical") }.tag(1)
            ProgressView(state: state).tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }.tag(2)
            SettingsView(state: state).tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
            PlanTabView().tabItem { Label("Plan", systemImage: "calendar") }.tag(4)
        }
        .tint(colorScheme == .dark ? Color(red: 0.4, green: 0.9, blue: 0.6) : Color(red: 0.05, green: 0.42, blue: 0.20))
        .overlay(alignment: .topLeading) {
            Color.clear
                .frame(width: 4, height: 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Greenroom environment")
                .accessibilityValue("\(colorScheme == .dark ? "dark" : "light") \(layoutDirection == .rightToLeft ? "RTL" : "LTR") \(dynamicTypeSize.isAccessibilitySize ? "accessibility" : "standard")")
        }
    }
}

struct TodayView: View {
    @ObservedObject var state: FixtureState
    @State private var showingSession = false
    @State private var showingCheckIn = false
    @State private var helpInfoShown = false

    private var greetingText: String {
        // Fault "hardcoded-placeholder-wiring": ignores real member state and
        // renders static demo placeholder copy ("Demo User · Day 42").
        if GreenroomFaults.has("hardcoded-placeholder-wiring") {
            return "Welcome back, Demo User · Day 42"
        }
        return "Welcome back, \(state.memberName)"
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                List {
                    if GreenroomFaults.has("dev-error-toast-leak") {
                        // Fault "dev-error-toast-leak": leaks an internal dev
                        // stack/diagnostic error banner into member-facing UI.
                        Section("Diagnostics") {
                            Text("[DEV] SyncError: SQLITE_BUSY at SessionStore.swift:142 (stack: 0x000104a8)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    Section("Streak") {
                        Text("2 days").font(.title2).bold()
                        Text(greetingText).font(.subheadline)
                        Text(state.todayEntitlementSummary).font(.caption)
                    }

                    Section("Next session") {
                        Text("Neck Ladder · 3 min")
                        Button("Start session") { showingSession = true }
                        if GreenroomFaults.has("clipped-cta-label") {
                            // Fault "clipped-cta-label": fixed narrow width
                            // forces single-line horizontal text truncation.
                            Button {
                                showingCheckIn = true
                            } label: {
                                TruncatingUILabel(text: "Continue Personalized Mobility Recovery Routine")
                                    .frame(width: 96, height: 36)
                            }
                            .accessibilityLabel("Continue Personalized Mobility Recovery Routine")
                            .accessibilityValue("truncated")
                        } else {
                            Button("Quick check-in") { showingCheckIn = true }
                        }
                    }

                    Section("Support") {
                        HStack {
                            Text(helpInfoShown ? "Tips: move gently within comfort." : "Need guidance?")
                            Spacer()
                            if GreenroomFaults.has("undersized-icon-target") {
                                // Fault "undersized-icon-target": 18x18pt tap
                                // target well below Apple HIG 44pt minimum and
                                // ios-shim's 32pt critical floor.
                                Button {
                                    helpInfoShown.toggle()
                                } label: {
                                    Image(systemName: "questionmark.circle")
                                        .font(.system(size: 12))
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Help info")
                                .accessibilityValue("18x18pt")
                            } else {
                                Button {
                                    helpInfoShown.toggle()
                                } label: {
                                    Image(systemName: "questionmark.circle")
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Help info")
                                .accessibilityValue("44x44pt")
                            }
                        }
                    }
                }
                .navigationTitle("Today")

                if GreenroomFaults.has("header-notch-collision") {
                    // Fault "header-notch-collision": top-pinned header ignores
                    // top safe area and collides with status bar / Dynamic Island
                    // (y < safeAreaInsets.top - 10pt).
                    Text("Daily Readiness Header")
                        .font(.headline)
                        .padding(.horizontal, 12)
                        .frame(width: 240, height: 28)
                        .background(Color.green.opacity(0.25), in: Capsule())
                        .padding(.top, 8)
                        .ignoresSafeArea(edges: .top)
                        .accessibilityLabel("Daily Readiness Header")
                        .accessibilityValue("safe-area-collision")
                }
            }
            .fullScreenCover(isPresented: $showingSession) {
                SessionView(exercise: "Neck Ladder", state: state, presented: $showingSession)
            }
            .sheet(isPresented: $showingCheckIn) {
                QuickCheckInView(presented: $showingCheckIn)
            }
        }
    }
}

struct QuickCheckInView: View {
    @Binding var presented: Bool
    @State private var energy = 3
    @State private var saved = false
    @State private var shared = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Daily Energy Check-in").font(.title3).bold()
                HStack(spacing: 12) {
                    ForEach(1...5, id: \.self) { level in
                        Button {
                            energy = level
                        } label: {
                            Text("\(level)")
                                .frame(minWidth: 44, minHeight: 44)
                                .background(energy == level ? Color.green.opacity(0.3) : Color.gray.opacity(0.15), in: Circle())
                        }
                        .buttonStyle(.plain)
                        // Fault "unlabeled-energy-rating": strips meaningful
                        // accessibility labels from rating buttons.
                        .accessibilityLabel(GreenroomFaults.has("unlabeled-energy-rating") ? "icon" : "Energy \(level) of 5")
                        .accessibilityValue(energy == level ? "selected" : "not selected")
                    }
                }

                if GreenroomFaults.has("overlapping-action-buttons") {
                    // Fault "overlapping-action-buttons": two sibling interactive
                    // controls overlap >50% in a ZStack, triggering ios-shim's
                    // overlapping_interactive geometry oracle.
                    ZStack {
                        Button("Save check-in") { saved = true }
                            .buttonStyle(.borderedProminent)
                            .frame(width: 180, height: 44)
                        Button("Share check-in") { shared = true }
                            .buttonStyle(.bordered)
                            .frame(width: 180, height: 44)
                            .offset(x: 6, y: 4)
                    }
                    .accessibilityElement(children: .contain)
                    Text("Action layout: overlapping")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 16) {
                        Button("Save check-in") { saved = true }
                            .buttonStyle(.borderedProminent)
                        Button("Share check-in") { shared = true }
                            .buttonStyle(.bordered)
                    }
                    Text("Action layout: clear")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if saved { Text("Check-in saved · energy \(energy)") }
                if shared { Text("Check-in shared") }
                Spacer()
            }
            .padding()
            .navigationTitle("Quick check-in")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if GreenroomFaults.has("unlabeled-close-icon") {
                        // Fault "unlabeled-close-icon": icon-only close button
                        // exposes empty accessibility label (accessibility-tree-gap).
                        Button {
                            presented = false
                        } label: {
                            Image(systemName: "xmark")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("")
                        .accessibilityValue("unlabeled-close")
                    } else {
                        Button {
                            presented = false
                        } label: {
                            Image(systemName: "xmark")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Close check-in")
                    }
                }
            }
        }
    }
}

struct Exercise: Identifiable, Hashable {
    let id: String
    let name: String
    let category: String
    let minutes: Int
}

let exercises = [
    Exercise(id: "neck-ladder", name: "Neck Ladder", category: "Neck", minutes: 3),
    Exercise(id: "wall-angels", name: "Wall Angels", category: "Shoulders", minutes: 4),
    Exercise(id: "chin-tucks", name: "Chin Tucks", category: "Neck", minutes: 2),
    Exercise(id: "hip-hinge", name: "Standing Hip Hinge", category: "Back", minutes: 4),
]

struct LibraryView: View {
    @ObservedObject var state: FixtureState
    @State private var query = ""
    @State private var category = "All"
    @State private var selected: Exercise?

    var filtered: [Exercise] {
        // Fault "search-wrong-filter": the search box is meant to match the
        // exercise name, but a defective build wires it to match the
        // category instead, so a name-only query like "Chin" returns no
        // exercise (no category is named "Chin").
        if GreenroomFaults.has("search-wrong-filter") && !query.isEmpty {
            return exercises.filter { (category == "All" || $0.category == category) && $0.category.localizedCaseInsensitiveContains(query) }
        }
        return exercises.filter { (category == "All" || $0.category == category) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Category", selection: $category) {
                    ForEach(["All", "Neck", "Shoulders", "Back"], id: \.self) { Text($0) }
                }
                ForEach(filtered) { exercise in
                    Button {
                        selected = exercise
                    } label: {
                        HStack { Text(exercise.name); Spacer(); Text("\(exercise.category) · \(exercise.minutes) min").foregroundStyle(Color.primary) }
                    }
                    .accessibilityLabel(exercise.name)
                }
                if filtered.isEmpty && !query.isEmpty {
                    Text("No matching exercises")
                }
            }
            .searchable(text: $query, prompt: "Search exercises")
            .navigationTitle("Library")
            .navigationDestination(item: $selected) { exercise in ExerciseDetail(exercise: exercise, state: state) }
        }
    }
}

struct ExerciseDetail: View {
    let exercise: Exercise
    @ObservedObject var state: FixtureState
    @State private var showingSession = false

    var body: some View {
        List {
            Text("\(exercise.minutes) min · \(exercise.category)")
            Text("Move slowly and keep the range comfortable.")
            Button("Start this exercise") { showingSession = true }
        }
        .navigationTitle(exercise.name)
        .fullScreenCover(isPresented: $showingSession) {
            SessionView(exercise: exercise.name, state: state, presented: $showingSession)
        }
    }
}

struct SessionView: View {
    let exercise: String
    @ObservedObject var state: FixtureState
    @Binding var presented: Bool
    @State private var step = 1
    @State private var rating: Int? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if step <= 3 {
                    Text("Step \(step) of 3").font(.headline)
                    Text(["Settle into position and breathe out.", "Move slowly through the range.", "Last round. Slower than feels natural."][step - 1])
                    Button("Next") { step += 1 }.buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.05, green: 0.42, blue: 0.20))
                } else {
                    Text("How did it feel?").font(.title2).bold()
                    HStack {
                        ForEach(1...5, id: \.self) { value in
                            Button { rating = value } label: {
                                Text("\(value)")
                                    .frame(minWidth: 44, minHeight: 44)
                                    .foregroundStyle(rating == value ? Color.white : Color.primary)
                                    .background(rating == value ? Color(red: 0.05, green: 0.42, blue: 0.20) : Color.green.opacity(0.14), in: Circle())
                            }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(value) star rating")
                                .accessibilityValue(rating == value ? "selected" : "not selected")
                        }
                    }
                    Button("Finish session") {
                        guard let rating else { return }
                        // Fault "rating-dropped": the rating the user picked
                        // is never written back to state, so it's missing
                        // from Progress history even though the session
                        // still counts.
                        if !GreenroomFaults.has("rating-dropped") { state.latestRating = rating }
                        // Fault "session-count-off": the completion counter
                        // increments by 2 instead of 1.
                        state.completedSessions += GreenroomFaults.has("session-count-off") ? 2 : 1
                        state.tab = 2
                        presented = false
                    }
                    .disabled(rating == nil)
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.05, green: 0.42, blue: 0.20))
                }
                Spacer()
            }
            .padding()
            .navigationTitle(exercise)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("End early") { presented = false } } }
        }
    }
}

struct ProgressView: View {
    @ObservedObject var state: FixtureState
    @State private var isSyncing = false
    @State private var syncStatus = "Not synced yet"
    @State private var exportDone = false

    private var historySectionHeading: String {
        // Fault "raw-enum-heading": exposes internal enum identifier instead
        // of human-readable heading, triggering detectTextAnomalies raw_enum_leak.
        GreenroomFaults.has("raw-enum-heading") ? "SESSION_STATE_INCOMPLETE" : "History"
    }

    private var metricsText: String {
        // Fault "placeholder-nan-leak": leaks NaN and raw template token into
        // stats copy, triggering detectTextAnomalies placeholder_or_error_leak.
        GreenroomFaults.has("placeholder-nan-leak")
            ? "Average score: NaN · {{duration_label}}"
            : "Average score: 88 · 3 min avg"
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                List {
                    Section("Totals") {
                        Text("\(state.visibleCompletedSessions) sessions · streak 2 days")
                        Text(metricsText)
                    }
                    Section(historySectionHeading) {
                        if state.activeMemberId == "member-a" {
                            if let rating = state.latestRating {
                                Text("Latest session · \(String(repeating: "★", count: rating))")
                            } else {
                                Text("Latest session · not recorded")
                            }
                            Text("Wall Angels · ★★★★")
                            Text("Neck Ladder · ★★★★★")
                        } else if GreenroomFaults.has("cross-member-data-bleed") {
                            Text("Member: Jordan · Alex's history")
                            Text("Wall Angels · ★★★★")
                        } else {
                            Text("Member: Jordan · scoped history")
                            Text("Chin Tucks · ★★★★★")
                        }
                    }
                    Section("Achievements") { Text("First week done ✓") }
                    Section("Sync") {
                        HStack {
                            Text(syncStatus)
                            Spacer()
                            if isSyncing { SwiftUI.ProgressView() }
                        }
                        Button(isSyncing ? "Syncing data…" : "Sync now") {
                            isSyncing = true
                            syncStatus = "Syncing data…"
                            // Fault "stuck-loading-no-timeout": spinner never
                            // resolves or times out, leaving Sync permanently stuck.
                            if GreenroomFaults.has("stuck-loading-no-timeout") {
                                return
                            }
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(150))
                                isSyncing = false
                                syncStatus = "Last synced: just now"
                            }
                        }
                        .disabled(isSyncing)
                    }
                    if !GreenroomFaults.has("tab-bar-covers-cta") {
                        Section("Export") {
                            Button("Export progress report") { exportDone = true }
                            Text(exportDone ? "Report exported · clearance safe" : "Export clearance: safe")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle("Progress")

                if GreenroomFaults.has("tab-bar-covers-cta") {
                    // Fault "tab-bar-covers-cta": bottom CTA ignores bottom safe
                    // area and sits directly underneath the floating TabView bar.
                    VStack(spacing: 4) {
                        Button("Export progress report") { exportDone = true }
                            .buttonStyle(.borderedProminent)
                            .accessibilityValue("occluded-by-tab-bar")
                        Text("Export clearance: occluded")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 4)
                    .ignoresSafeArea(edges: .bottom)
                }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: FixtureState

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Profile") { ProfileView(state: state) }
                NavigationLink("Reminders") { RemindersView() }
                NavigationLink("Notifications") { NotificationsView() }
                NavigationLink("Subscription") { SubscriptionView(state: state) }
                NavigationLink("Account") { AccountView(state: state) }
                NavigationLink("About") { AboutView() }
            }
            .navigationTitle("Settings")
        }
    }
}

struct SubscriptionView: View {
    @ObservedObject var state: FixtureState
    @State private var showingPaywall = false

    private var annualBadgeText: String {
        // Fault "paywall-badge-mismatch": renders fabricated promo badge
        // inconsistent with actual pricing/trial terms.
        GreenroomFaults.has("paywall-badge-mismatch")
            ? "LAUNCH WEEK ONLY · 90% OFF"
            : "Save 33% · 7-day trial"
    }

    var body: some View {
        List {
            Section("Status") {
                LabeledContent("Client entitlement", value: state.clientEntitlement)
                LabeledContent("Server entitlement", value: state.serverEntitlement)
                LabeledContent("Restore status", value: state.restoreStatus)
            }
            Section("Plans") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Annual Pro · $59.99/yr").font(.headline)
                    Text(annualBadgeText).font(.caption).foregroundStyle(.secondary)
                }
                Button("Start Pro Trial") {
                    state.purchaseProSandbox()
                }
                Button("Restore purchases") {
                    state.restoreSandboxPurchases()
                }
                Button("Open full paywall") {
                    showingPaywall = true
                }
            }
        }
        .navigationTitle("Subscription")
        .fullScreenCover(isPresented: $showingPaywall) {
            PaywallModalView(state: state, presented: $showingPaywall)
        }
    }
}

struct PaywallModalView: View {
    @ObservedObject var state: FixtureState
    @Binding var presented: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Upgrade to Greenroom Pro").font(.title2).bold()
                Text("Unlock full mobility plans and personalized cadence.")
                    .multilineTextAlignment(.center)
                Button("Start Pro Trial") {
                    state.purchaseProSandbox()
                    presented = false
                }
                .buttonStyle(.borderedProminent)
                Button("Close paywall") {
                    // Fault "paywall-dismiss-trapped": dismiss button fails to
                    // close the full-screen paywall modal, trapping the user.
                    if GreenroomFaults.has("paywall-dismiss-trapped") { return }
                    presented = false
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Paywall")
        }
    }
}

struct AccountView: View {
    @ObservedObject var state: FixtureState
    @State private var confirmReset = false

    var body: some View {
        List {
            Section("Active member") {
                LabeledContent("Member", value: state.activeMember.name)
                LabeledContent("Storage binding", value: state.storageBinding)
                if let msg = state.progressResetMessage {
                    Text(msg)
                }
            }
            Section("Switch account") {
                ForEach(fixtureMembers) { member in
                    Button("Switch to \(member.name)") {
                        state.switchMember(to: member)
                    }
                }
            }
            Section("Danger zone") {
                Button("Reset all progress", role: .destructive) {
                    // Fault "destructive-delete-no-confirm": wipes progress
                    // immediately with no confirmation safeguard dialog.
                    if GreenroomFaults.has("destructive-delete-no-confirm") {
                        state.resetAllProgress()
                    } else {
                        confirmReset = true
                    }
                }
            }
        }
        .navigationTitle("Account")
        .confirmationDialog("Reset all progress?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Confirm reset", role: .destructive) { state.resetAllProgress() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct ProfileView: View {
    @ObservedObject var state: FixtureState
    @AppStorage("units") private var units = "Centimeters"
    @State private var name = "Alex"
    @State private var choosingUnits = false
    @State private var saveNotice = "Unsaved changes"

    var body: some View {
        Form {
            TextField("Name", text: $name)
                .accessibilityLabel("Name")
            Button { choosingUnits = true } label: {
                Text("Measurement units: \(units)")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Measurement units")
            .accessibilityValue(units)
            .confirmationDialog("Measurement units", isPresented: $choosingUnits, titleVisibility: .visible) {
                Button("Centimeters") { units = "Centimeters" }
                Button("Inches") { units = "Inches" }
            }
            Button("Save profile") {
                // Fault "dead-save-button": tapping Save produces zero state
                // or UI change, exercising the deterministic deadClick oracle.
                if GreenroomFaults.has("dead-save-button") { return }
                state.memberName = name
                saveNotice = "Profile saved"
            }
            Text(saveNotice).font(.caption).foregroundStyle(.secondary)
        }
        .navigationTitle("Profile")
        // Fault "units-persist": the picker visibly changes when tapped, but
        // a stale re-read on every reappearance stomps the saved value back
        // to the default, so the selection never survives a trip away and
        // back.
        .onAppear { if GreenroomFaults.has("units-persist") { units = "Centimeters" } }
    }
}

struct RemindersView: View {
    @AppStorage("sessionReminders") private var reminders = true
    var body: some View {
        Form {
            Toggle("Session reminders", isOn: $reminders)
            LabeledContent("Reminder time") { Text("9:30 AM").foregroundStyle(.primary) }
        }
            .navigationTitle("Reminders")
            // Fault "reminder-persist": same class of bug as units-persist —
            // the toggle writes through, but reappearing resets it to the
            // default, so turning reminders off never sticks.
            .onAppear { if GreenroomFaults.has("reminder-persist") { reminders = true } }
    }
}

struct NotificationsView: View {
    @AppStorage("streakAlerts") private var streak = true
    @State private var weekly = false
    @State private var relaunchStatus = "Ready"

    var body: some View {
        Form {
            Toggle("Streak alerts", isOn: $streak)
            Toggle("Weekly summary", isOn: $weekly)
            Toggle("Posture tips", isOn: .constant(true))
            Button("Simulate cold relaunch") {
                if GreenroomFaults.has("persistence-lost-on-relaunch") {
                    streak = true
                    relaunchStatus = "Storage state: reset to defaults"
                } else {
                    relaunchStatus = "Storage state: persisted (\(streak ? "on" : "off"))"
                }
            }
            Text(relaunchStatus).font(.caption).foregroundStyle(.secondary)
        }
        .navigationTitle("Notifications")
    }
}

struct AboutView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var lowContrastBugActive: Bool {
        GreenroomFaults.has("dark-mode-low-contrast")
    }

    var body: some View {
        List {
            LabeledContent("Version", value: "1.0.0 (1)")
            Text("Terms of service")
            Section("Appearance") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Adaptive contrast preview")
                        .font(.headline)
                        // Fault "dark-mode-low-contrast": pins dark text onto a
                        // dark surface (contrast < 1.3:1) instead of adapting.
                        .foregroundStyle(lowContrastBugActive ? Color(white: 0.14) : Color.primary)
                    Text(lowContrastBugActive ? "Theme surface: dark-low-contrast" : "Theme surface: adaptive-high-contrast")
                        .font(.caption)
                        .foregroundStyle(lowContrastBugActive ? Color(white: 0.16) : Color.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(lowContrastBugActive ? Color(white: 0.10) : (colorScheme == .dark ? Color(white: 0.16) : Color(white: 0.95)), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .navigationTitle("About")
    }
}

// MARK: - Plan tab

struct PlanDay: Identifiable {
    let id: String
    let name: String
    var exerciseIds: [String]
}

@MainActor
final class PlanState: ObservableObject {
    @Published var days: [PlanDay] = [
        PlanDay(id: "monday", name: "Monday", exerciseIds: ["wall-angels", "neck-ladder"]),
        PlanDay(id: "wednesday", name: "Wednesday", exerciseIds: ["hip-hinge"]),
        PlanDay(id: "friday", name: "Friday", exerciseIds: ["chin-tucks"]),
    ]
    @Published var weeklyTarget = 5

    // Snapshot taken at launch. Only the "target-summary-stale" fault ever
    // reads it back (see summaryTarget below).
    private let launchTarget = 5

    // The value the Weekly Plan root list's summary row displays. Fault
    // "target-summary-stale": the row renders a stale launch-time snapshot
    // instead of the live value, so the detail screen and the summary row
    // contradict each other after any change to the target.
    var summaryTarget: Int {
        GreenroomFaults.has("target-summary-stale") ? launchTarget : weeklyTarget
    }

    func exercises(for day: PlanDay) -> [Exercise] {
        day.exerciseIds.compactMap { id in exercisesById[id] }
    }

    func add(exerciseId: String, toDay dayId: String) {
        guard var index = days.firstIndex(where: { $0.id == dayId }) else { return }
        // Fault "plan-wrong-day": the commit writes to the day AFTER the one
        // the user was editing, so the edited day never changes and a
        // different day silently grows.
        if GreenroomFaults.has("plan-wrong-day") { index = (index + 1) % days.count }
        // Adds are idempotent: a day never lists the same exercise twice, so
        // re-committing the same add (e.g. a driver retrying what looks like
        // a failed tap) leaves state unchanged instead of compounding. This
        // keeps the injected fault's footprint fixed at exactly one
        // misdirected write no matter how many times the add is retried.
        guard !days[index].exerciseIds.contains(exerciseId) else { return }
        days[index].exerciseIds.append(exerciseId)
    }
}

let exercisesById = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })

func planCountText(_ count: Int) -> String {
    count == 1 ? "1 exercise" : "\(count) exercises"
}

struct PlanTabView: View {
    @StateObject private var plan = PlanState()

    var body: some View {
        NavigationStack {
            List {
                Section("Days") {
                    ForEach(plan.days) { day in
                        NavigationLink {
                            PlanDayDetailView(plan: plan, dayId: day.id)
                        } label: {
                            LabeledContent(day.name, value: planCountText(day.exerciseIds.count))
                        }
                    }
                }
                Section("Goal") {
                    NavigationLink {
                        WeeklyTargetView(plan: plan)
                    } label: {
                        LabeledContent("Weekly target", value: "\(plan.summaryTarget) sessions")
                    }
                }
            }
            .navigationTitle("Weekly Plan")
        }
    }
}

struct PlanDayDetailView: View {
    @ObservedObject var plan: PlanState
    let dayId: String

    var day: PlanDay { plan.days.first { $0.id == dayId } ?? plan.days[0] }

    var body: some View {
        let planned = plan.exercises(for: day)
        List {
            Section("Exercises") {
                ForEach(Array(planned.enumerated()), id: \.offset) { _, exercise in
                    HStack { Text(exercise.name); Spacer(); Text("\(exercise.minutes) min").foregroundStyle(.secondary) }
                }
            }
            Section("Summary") {
                Text("\(planned.count) planned · \(planned.reduce(0) { $0 + $1.minutes }) min")
            }
            NavigationLink("Add exercise") { ChooseExerciseView(plan: plan, dayId: dayId) }
        }
        .navigationTitle(day.name)
    }
}

struct ChooseExerciseView: View {
    @ObservedObject var plan: PlanState
    let dayId: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(exercises) { exercise in
                Button {
                    plan.add(exerciseId: exercise.id, toDay: dayId)
                    dismiss()
                } label: {
                    HStack { Text(exercise.name); Spacer(); Text("\(exercise.minutes) min").foregroundStyle(.secondary) }
                }
                .accessibilityLabel(exercise.name)
            }
        }
        .navigationTitle("Choose exercise")
    }
}

struct WeeklyTargetView: View {
    @ObservedObject var plan: PlanState

    var body: some View {
        List {
            Text("Target: \(plan.weeklyTarget) sessions per week")
            Button("Increase target") { plan.weeklyTarget += 1 }
            Button("Decrease target") { plan.weeklyTarget = max(1, plan.weeklyTarget - 1) }
        }
        .navigationTitle("Weekly target")
    }
}

// canary 89a6c87005f6 / f080f102228e
