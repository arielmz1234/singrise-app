import AVFoundation
import SwiftUI
import SingCore

/// Shown right after the song: your performance, and a big button to send it to someone.
struct ShareView: View {
    var video: URL
    var done: () -> Void
    @State private var isLoud = false
    @State private var hasSettled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Share your\nperformance?").font(Theme.poster(32)).foregroundStyle(Theme.cream)
            LoopingVideo(url: video, isLoud: isLoud)
                .accessibilityElement().accessibilityLabel("Your video")
                .aspectRatio(9 / 16, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 28))
                .overlay(alignment: .topTrailing) {
                    Button(isLoud ? "Sound off" : "Sound on", systemImage: isLoud ? "speaker.wave.2.fill" : "speaker.slash.fill") { isLoud.toggle() }
                        .buttonStyle(RoundButton()).foregroundStyle(Theme.cream).padding(10)
                        .accessibilityIdentifier("sound")
                }
                .frame(maxWidth: .infinity)
            Button { isLoud = false; ShareMenu.open(with: video) } label: { Label("Share video", systemImage: "square.and.arrow.up") }
                .buttonStyle(SunButton())
                .accessibilityIdentifier("share")
            Button("Not now", action: done)
                .font(.headline).foregroundStyle(Theme.cream).frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("done")
            Text("The video is only on this phone. It's deleted when you leave this screen, unless you share or save it.")
                .font(.footnote).foregroundStyle(Theme.cream.opacity(0.65))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.night)
        // While it slides up, a tap meant for Share can land on Not now, and the video is gone.
        .allowsHitTesting(hasSettled)
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            hasSettled = true
        }
    }
}

/// iOS's own sharing menu, given the video and nothing else. With a title or a link next to it, some
/// apps send it as a document instead of a video. It's opened straight from the screen, as iOS expects:
/// inside a sheet of ours it sometimes came up empty.
@MainActor
private enum ShareMenu {
    static func open(with video: URL) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              var top = (scene.keyWindow ?? scene.windows.first)?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard !(top is UIActivityViewController) else { return }
        let menu = UIActivityViewController(activityItems: [video], applicationActivities: nil)
        menu.popoverPresentationController?.sourceView = top.view
        top.present(menu, animated: true)
    }
}

private struct LoopingVideo: UIViewRepresentable {
    var url: URL
    var isLoud: Bool

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var looper: AVPlayerLooper?
        let player = AVQueuePlayer()
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.looper = AVPlayerLooper(player: view.player, templateItem: AVPlayerItem(url: url))
        (view.layer as? AVPlayerLayer)?.player = view.player
        (view.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        view.player.isMuted = !isLoud
        view.player.play()
        return view
    }

    func updateUIView(_ view: Screen, context: Context) { view.player.isMuted = !isLoud }
    static func dismantleUIView(_ view: Screen, coordinator: ()) { view.player.pause() }
}
