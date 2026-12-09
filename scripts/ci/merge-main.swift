// Проверка MediaMerger (тот же код, что в iOS-приложении).
import AVFoundation

@main
struct MergeCheck {
    static func main() async throws {
        let args = CommandLine.arguments
        let video = URL(fileURLWithPath: args[1])
        let audio = URL(fileURLWithPath: args[2])
        let output = URL(fileURLWithPath: args[3])
        try await MediaMerger.merge(video: video, audio: audio, into: output)
        let asset = AVURLAsset(url: output)
        let videoTracks = try await asset.loadTracks(withMediaType: .video).count
        let audioTracks = try await asset.loadTracks(withMediaType: .audio).count
        let duration = try await asset.load(.duration).seconds
        print("merged: video tracks \(videoTracks), audio tracks \(audioTracks), duration \(Int(duration))s")
        if videoTracks != 1 || audioTracks != 1 { exit(1) }
    }
}
