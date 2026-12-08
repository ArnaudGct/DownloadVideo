import SwiftUI

struct OutputControls: View {
  @Binding var options: Options

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      row(
        "Sortie", $options.mode, ["edit", "source", "audio"],
        ["Vidéo", "Pistes d’origine", "Audio seul"])
      if options.mode == "edit" {
        row(
          "Conteneur", Binding(get: { options.container }, set: { options.selectContainer($0) }),
          ["mp4", "mov", "mkv", "webm"], ["MP4", "MOV", "MKV", "WebM"])
        row(
          "Codec vidéo", Binding(get: { options.videoCodec }, set: { options.codec = $0 }),
          options.codecs, options.codecs.map(Options.codecName))
      }
      if options.mode == "audio" {
        row(
          "Format audio", $options.audio, ["wav", "m4a", "mp3", "flac"],
          ["WAV", "M4A", "MP3", "FLAC"])
      } else {
        row(
          "Résolution", $options.quality, ["best", "2160", "1440", "1080", "720", "480"],
          ["Source", "2160p", "1440p", "1080p", "720p", "480p"])
        if options.mode == "source" {
          Text("MKV · Pistes vidéo et audio d’origine").font(Studio.font(12)).foregroundStyle(
            .secondary)
        }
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
