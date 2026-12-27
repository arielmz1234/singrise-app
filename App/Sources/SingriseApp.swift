import SwiftUI
import SingCore

@main
struct SingriseApp: App {
    init() {
        // Any video left behind if the app was closed mid-song.
        Recorder.deleteAll()
        #if DEBUG
        Demo.prepare()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(AppModel.shared)
                .preferredColorScheme(.dark)
                .tint(Theme.sun)
        }
    }
}

extension View {
    /// Practice opens over the sheet it was started from.
    func practiceOnTop() -> some View { modifier(PracticeOnTop()) }
}

private struct PracticeOnTop: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content.overlay {
            if let ring = model.ringing, ring.isPractice { SingView(ring: ring).id(ring.id) }
        }
        .interactiveDismissDisabled(model.ringing != nil)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @State private var incoming: Song?

    var body: some View {
        @Bindable var model = model
        ZStack {
            HomeView()
            if let ring = model.ringing, !ring.isPractice {
                SingView(ring: ring).id(ring.id).transition(.opacity)
            }
        }
        .fullScreenCover(item: $incoming) { song in
            NavigationStack { SongEditor(song: song, isNew: true) }.practiceOnTop()
        }
        // Whatever is open closes, so nothing hides a ringing alarm.
        .onChange(of: model.ringing) { _, ring in if ring?.isPractice == false { incoming = nil } }
        .alert("Heads up", isPresented: .init(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: { Text(model.problem ?? "") }
        .task { await Alarms.shared.watch() }
        .task(id: scene) {
            guard scene == .active else { return }
            Alarms.shared.sync()
            while !Task.isCancelled {
                model.checkRinging()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onOpenURL { url in
            Task {
                do { incoming = try await SongImport.add(url) } catch { model.problem = error.localizedDescription }
            }
        }
    }
}
