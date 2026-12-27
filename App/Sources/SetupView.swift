import AVFoundation
import Speech
import SwiftUI

enum Readiness {
    @MainActor static var allOK: Bool { Alarms.shared.isAllowed && Access.micOK && Access.speechOK && Access.cameraOK }
    @MainActor static var anyUnasked: Bool {
        (!Alarms.shared.isAllowed && !Alarms.shared.isDenied)
            || AVAudioApplication.shared.recordPermission == .undetermined
            || SFSpeechRecognizer.authorizationStatus() == .notDetermined
            || AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
    }
}

struct SetupView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var refresh = 0
    @State private var asking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Before you\ngo to sleep").font(Theme.poster(32)).foregroundStyle(Theme.cream).padding(.top, 34)
                VStack(spacing: 10) {
                    row("alarm.fill", "Alarms", "Ring even in silent mode or Focus.", Alarms.shared.isAllowed)
                    row("mic.fill", "Microphone", "Hear you sing, and give your video its sound.", Access.micOK)
                    row("text.bubble.fill", "Speech recognition", "Check the words. For some languages Apple does this on its servers.", Access.speechOK)
                    row("camera.fill", "Camera", "Film you singing, so you can share it. The video stays on this phone unless you do.", Access.cameraOK)
                }
                .id(refresh)
                if Readiness.allOK {
                    Button("All set") { dismiss() }.buttonStyle(SunButton())
                } else if Readiness.anyUnasked {
                    Button("Allow") { ask() }.buttonStyle(SunButton()).disabled(asking).accessibilityIdentifier("allow")
                } else {
                    Text("Something is switched off. Turn it on in Settings, or the alarm won't work properly.")
                        .foregroundStyle(Theme.cream.opacity(0.8))
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(SunButton())
                }
                Text("Turn the volume up before bed. Once the app is open, the song plays at your phone's normal volume.")
                    .font(.footnote).foregroundStyle(Theme.cream.opacity(0.65))
            }
            .padding(22)
        }
        .background(Theme.night)
        .presentationDragIndicator(.visible)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
    }

    private func row(_ icon: String, _ name: String, _ why: String, _ ok: Bool) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.title2).foregroundStyle(Theme.coral).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline).foregroundStyle(Theme.cream)
                Text(why).font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7))
            }
            Spacer(minLength: 0)
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .font(.title2).foregroundStyle(ok ? Theme.sun : Theme.cream.opacity(0.3))
                .accessibilityLabel(ok ? "Allowed" : "Not allowed yet")
        }
        .padding(16)
        .background(Theme.panel, in: .rect(cornerRadius: 22))
    }

    private func ask() {
        asking = true
        Task {
            _ = await Alarms.shared.ask()
            refresh += 1
            _ = await Access.askMic()
            refresh += 1
            _ = await Access.askSpeech()
            refresh += 1
            _ = await Access.askCamera()
            asking = false
            refresh += 1
            Alarms.shared.sync()
            if Readiness.allOK { dismiss() }
        }
    }
}
