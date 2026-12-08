import SwiftUI

struct OutputControls: View {
  @Binding var options: Options

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      row("Sortie", $options.mode, ["edit", "audio"], ["Vidéo", "Audio"])
      if options.mode == "edit" {
        row("Conteneur", $options.container, ["mp4", "mov", "mkv"], ["MP4", "MOV", "MKV"])
      }
      if options.mode == "audio" {
        row(
          "Format audio", $options.audio, ["wav", "m4a", "mp3", "flac"],
          ["WAV", "M4A", "MP3", "FLAC"])
      } else {
        row(
          "Résolution", $options.quality, ["best", "2160", "1440", "1080", "720", "480"],
          ["Source", "2160p", "1440p", "1080p", "720p", "480p"])
      }
    }
  }

  private func row(
    _ title: String, _ selection: Binding<String>, _ values: [String], _ labels: [String]
  ) -> some View {
    HStack(spacing: 10) {
      Text(title).font(Studio.font(13, .medium)).foregroundStyle(.secondary).frame(
        width: 76, alignment: .leading)
      Picker(title, selection: selection) {
        ForEach(values.indices, id: \.self) { i in Text(labels[i]).tag(values[i]) }
      }.labelsHidden().pickerStyle(.segmented).fixedSize()
    }
  }
}
