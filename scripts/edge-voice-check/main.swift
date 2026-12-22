// Tries the free Edge voice as the app uses it (Nameh/Services/EdgeTTS.swift). Run by .github/workflows/voice.yml.
import Foundation

// 1. The token for fixed times, compared with the values of the reference (edge-tts 7.3).
let expected: [(TimeInterval, String)] = [
    (1_700_000_000, "2CD23A2CA0B2595A-F3C846C370E05F9CC83ACC5F995C5F5D87A4D0F14CE8936A0F902E64099E38A2"),
    (1_789_000_000, "63DEFE91AD9FDACC-D4920F2673D134C3A79C63A155396BAC3F0BCCC008F7A8FB88A3D65ED4998B9A"),
    (1_797_900_000, "7EF9B252F6E187D8-4E16D9A91EDADCFF35A76F0FD3A79C5681F60C21510E09A879F59D7AD4C98BA3"),
]
var failed = false
for (time, token) in expected {
    let made = EdgeToken.value(at: Date(timeIntervalSince1970: time))
    print("token \(Int(time)): \(made == token ? "ok" : "WRONG \(made)")")
    if made != token { failed = true }
}
if CommandLine.arguments.contains("--offline") { exit(failed ? 1 : 0) }

// 2. The service itself.
let samples = [("fa", "fa-IR-DilaraNeural", "سلام! این یک آزمایش صدا است."), ("de", "de-DE-KatjaNeural", "Hallo, das ist ein Test."),
               ("en", "en-US-JennyNeural", "Hello & welcome, 5 < 7.\u{0B}Done.")]
for (lang, voice, text) in samples {
    do {
        let start = Date()
        let audio = try await EdgeTTS.synthesize(text, voice: voice, lang: lang)
        print("\(lang): \(audio.count) bytes of sound in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        if audio.count < 5_000 { failed = true }
    } catch {
        print("\(lang): FAILED \(error) – \(error.localizedDescription)")
        failed = true
    }
}
// 3. Text without anything to say: the app goes on with the next sentence.
do {
    let audio = try await EdgeTTS.synthesize("---- ***", voice: "fa-IR-DilaraNeural", lang: "fa")
    print("signs only: \(audio.count) bytes")
} catch EdgeTTS.Failure.noAudio {
    print("signs only: no sound (as expected)")
} catch {
    print("signs only: \(error)")
}
exit(failed ? 1 : 0)
