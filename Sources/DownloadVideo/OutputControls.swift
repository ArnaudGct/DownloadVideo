import SwiftUI

struct OutputControls: View {
  @Binding var options: Options

  private static let modes = [
    SegmentOption("edit", "Vidéo", icon: "film"),
    SegmentOption("audio", "Audio", icon: "waveform"),
  ]
  private static let containers = ["mp4", "mov", "mkv"].map { SegmentOption($0, $0.uppercased()) }
  private static let audioFormats = ["wav", "m4a", "mp3", "flac"].map { SegmentOption($0, $0.uppercased()) }
  private static let resolutions = [SegmentOption("best", "Source")]
    + ["2160", "1440", "1080", "720", "480"].map { SegmentOption($0, $0 + "p") }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      StudioSegments(title: "Sortie", selection: $options.mode, options: Self.modes)
      if options.mode == "audio" {
        StudioSegments(title: "Format audio", selection: $options.audio, options: Self.audioFormats)
      } else {
        StudioSegments(title: "Conteneur", selection: $options.container, options: Self.containers)
        StudioSegments(title: "Résolution", selection: $options.quality, options: Self.resolutions)
      }
    }
  }
}
