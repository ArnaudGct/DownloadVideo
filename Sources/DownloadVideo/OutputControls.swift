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
      row("Sortie", $options.mode, Self.modes)
      if options.mode == "audio" {
        row("Format audio", $options.audio, Self.audioFormats)
      } else {
        row("Conteneur", $options.container, Self.containers)
        row("Résolution", $options.quality, Self.resolutions)
      }
    }
  }

  private func row(_ title: String, _ selection: Binding<String>, _ choices: [SegmentOption]) -> some View {
    let label = Text(title).font(Studio.font(13, .medium)).foregroundStyle(.secondary)
    let segments = StudioSegments(title: title, selection: selection, options: choices).fixedSize()
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) { label.frame(width: 76, alignment: .leading); segments }
      VStack(alignment: .leading, spacing: 4) { label; segments }
    }
  }
}
