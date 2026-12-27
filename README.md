# Singrise

An iPhone alarm that plays your song and only stops when you sing it back to the selfie camera.

- `Packages/SingCore`: when to ring, reading lyrics, checking the singing. No screens. `swift test --package-path Packages/SingCore`
- `App/Sources`: the SwiftUI app. `Alarms.swift` talks to iOS's alarm system, `SingSession.swift` runs the singing screen.
- `AppTests`, `UITests`: importing a real MP3, and a real alarm on a simulated iPhone.
- `tools/make_songs.py`, `tools/make_icon.py`: make the built-in songs (our own recordings of public-domain songs) and the icon.
- `project.yml`: `xcodegen generate` makes the Xcode project (not in git).
- `TESTFLIGHT.md`: sending it to friends.

iOS always lets people slide an alarm to stop. So every ring has eight follow-ups lined up two minutes apart, and only singing removes them.
The song plays loud first, then quietly behind you while the app listens. The app measures how loudly the microphone picks up the song and ignores anything that soft, so the recording can't sing itself off (`Ears.swift`).
Your turns are filmed with the song mixed in quietly (`Recorder.swift`) and offered for sharing at the end. The video is deleted when that screen closes.
`tools/add_song.py` adds a finished recording with an .lrc file to the built-in songs. Those recordings aren't ours to give away, so they're only here locked (`added-songs.enc`): run `tools/lock-songs.sh` after adding one. Without its key the app still builds, with the four public-domain songs.
