import SleepFactorKit
import SwiftUI

@main
struct SleepFactorApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(.brand)
                .task { await model.run() }
                .onOpenURL { url in Task { await model.handle(url) } }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.refresh() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                    model.refresh()
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.phase {
            case .loading: LoadingView()
            case .needsSettings: NeedsSettingsView()
            case .signedOut: WelcomeView()
            case .onboarding: OnboardingView()
            case .ready: MainView()
            }
        }
        .animation(.default, value: model.phase)
        .sheet(isPresented: $model.isChoosingPassword) { NewPasswordView() }
        .alert("That link did not work", isPresented: .constant(model.linkProblem != nil), presenting: model.linkProblem) { _ in
            Button("OK") { model.linkProblem = nil }
        } message: { Text($0) }
    }
}

struct MainView: View {
    enum Tab: String { case today, journal, sleep, insights }

    @State private var tab = Tab.today
    @State private var journalDay: Day?
    #if DEBUG
    @State private var opened: String?
    #endif

    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Today", systemImage: "sun.horizon", value: Tab.today) {
                TodayView { day in
                    journalDay = day
                    tab = .journal
                } openInsights: {
                    tab = .insights
                }
            }
            SwiftUI.Tab("Journal", systemImage: "checklist", value: Tab.journal) { JournalView(requestedDay: $journalDay) }
            SwiftUI.Tab("Sleep", systemImage: "bed.double", value: Tab.sleep) { SleepView() }
            SwiftUI.Tab("Insights", systemImage: "sparkles", value: Tab.insights) { InsightsView() }
        }
        #if DEBUG
        // Lets screenshots.sh open the demo on a given screen: -tab sleep, or -open night.
        .onAppear {
            if let name = UserDefaults.standard.string(forKey: "tab"), let wanted = Tab(rawValue: name) { tab = wanted }
            opened = UserDefaults.standard.string(forKey: "open")
        }
        .fullScreenCover(item: $opened) { DemoScreen(name: $0) }
        #endif
    }
}

private struct LoadingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.syncState == .offline {
            ContentUnavailableView {
                Label("No connection", systemImage: "wifi.slash")
            } description: {
                Text("SleepFactor needs the internet the first time it opens your account.")
            } actions: {
                Button("Try again") { model.refresh() }.buttonStyle(.borderedProminent)
                Button("Sign out") { Task { await model.signOut() } }
            }
        } else {
            ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
        }
    }
}

/// Shown to a developer who has not filled in `Secrets.xcconfig` yet.
private struct NeedsSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Settings missing", systemImage: "key")
        } description: {
            Text("Copy Secrets.example.xcconfig to Secrets.xcconfig, fill it in, and build again.")
        } actions: {
            #if DEBUG
            Button("Look around with sample data") { model.startDemo() }.buttonStyle(.borderedProminent)
            #endif
        }
    }
}

#if DEBUG
extension String: @retroactive Identifiable {
    public var id: String { self }
}

private struct DemoScreen: View {
    let name: String
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            if name == "night" {
                NightView(day: model.today.previous)
            } else if name == "drinks", let habit = model.snapshot.journalHabits.first(where: \.isCaffeine) {
                DrinksView(habit: habit, day: model.today)
            } else if let insight = InsightEngine.highlights(from: model.reports, goal: model.goal, limit: 1).first {
                InsightView(insight: insight)
            }
        }
    }
}
#endif
