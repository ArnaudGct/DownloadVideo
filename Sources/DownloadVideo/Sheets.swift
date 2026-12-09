import AppKit
import SwiftUI

enum Sheet: Identifiable {
  case source(String)
  case retry(Operation)
  case details(Operation)
  case clear
  case legacy(OldProfile)
  var id: String {
    switch self {
    case .source(let u): return "source-" + u
    case .retry(let o): return "retry-" + o.id
    case .details(let o): return "details-" + o.id
    case .clear: return "clear"
    case .legacy: return "import"
    }
  }
}
struct SheetContent: View {
  let item: Sheet
  @ObservedObject var model: Workspace
  @Environment(\.dismiss) var dismiss
  var body: some View {
    Group {
      switch item {
      case .source, .retry: EditOptions(item: item, model: model)
      case .details(let op):
        let processing = op.result.flatMap { media in
          media.videoProcessing.map { method in
            [media.sourceVideo?.uppercased(), method].compactMap { $0 }.joined(separator: " → ")
          }
        }
        let diagnostic = [
          op.error?.diagnostic ?? op.status, op.options.label, op.result?.summary, processing, op.dateText,
          op.previousError.map { "Dernier échec avant relance — " + ($0.diagnostic ?? $0.message) },
        ]
        .compactMap { $0 }.joined(separator: "\n")
        VStack(alignment: .leading, spacing: 16) {
          Text("Détails du téléchargement").font(Studio.font(20, .semibold))
          Text(op.label).lineLimit(3).textSelection(.enabled)
          if let path = op.result?.path {
            Text(path).textSelection(.enabled).foregroundStyle(.secondary)
          }
          Text(diagnostic).textSelection(.enabled)
          HStack {
            Button("Copier le diagnostic") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(diagnostic, forType: .string)
            }.buttonStyle(StudioButton(primary: false))
            Spacer()
            Button("Fermer") { dismiss() }.buttonStyle(StudioButton(primary: true))
              .keyboardShortcut(.cancelAction)
          }
        }
      case .clear:
        confirmation(
          "Effacer l’historique ?", "Les fichiers téléchargés sont conservés dans leurs dossiers.",
          "Effacer", model.clear)
      case .legacy(let old):
        confirmation(
          "Importer depuis RemuxFast",
          "\(old.tasks.count) téléchargements retrouvés. Historique \(old.keep ? "activé" : "désactivé").\n\n"
            + (old.directory ?? model.preferences.directory), "Importer"
        ) { model.importOld(old) }
      }
    }.font(Studio.font(14)).padding(24).frame(width: 550)
  }
  private func confirmation(
    _ title: String, _ message: String, _ action: String, _ perform: @escaping () -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(title).font(Studio.font(20, .semibold))
      Text(message).textSelection(.enabled)
      HStack {
        Spacer()
        Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(
          StudioButton(primary: false))
        Button(action) {
          perform()
          dismiss()
        }.buttonStyle(StudioButton(primary: true)).keyboardShortcut(.defaultAction)
      }
    }
  }
}

struct EditOptions: View {
  let item: Sheet
  @ObservedObject var model: Workspace
  @ViewState private var options: Options
  @ViewState private var address: String
  @ViewState private var directory: String
  @Environment(\.dismiss) var dismiss
  init(item: Sheet, model: Workspace) {
    self.item = item
    self.model = model
    var opts = model.preferences.options
    var url = ""
    var folder = model.preferences.directory
    switch item {
    case .source(let u):
      url = u
      opts = model.draft.rows[u]?.options ?? opts
    case .retry(let op):
      url = op.url
      folder = op.directory
      opts = op.options.forDownload
    default: break
    }
    _options = ViewState(initialValue: opts)
    _address = ViewState(initialValue: url)
    _directory = ViewState(initialValue: folder)
  }
  private var retry: Bool {
    if case .retry = item { return true }
    return false
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(
        retry
          ? "Corriger le téléchargement"
          : (address.isEmpty ? "Options de sortie" : "Options de cette source")
      ).font(Studio.font(20, .semibold))
      if retry {
        VStack(alignment: .leading, spacing: 6) {
          FieldLabel("Lien de la source")
          TextField("Adresse HTTP ou HTTPS", text: $address).textFieldStyle(StudioInput())
        }
        VStack(alignment: .leading, spacing: 6) {
          FieldLabel("Destination de cette tâche")
          DirectoryButton(path: directory) {
            if let d = model.chooseFolder(directory) { directory = d }
          }
        }
      } else if !address.isEmpty {
        Text(address).lineLimit(2).foregroundStyle(.secondary).textSelection(.enabled)
      }
      OutputControls(options: $options)
      HStack {
        Spacer()
        Button("Annuler") { dismiss() }.buttonStyle(StudioButton(primary: false)).keyboardShortcut(
          .cancelAction)
        Button(retry ? "Relancer" : "Appliquer") {
          switch item {
          case .source(let u):
            model.draft.rows[u]?.options = options
            model.save()
          case .retry(let op):
            guard let url = SourceLinks.parse(address).first else { return }
            model.retry(op.id, url: url, directory: directory, options: options)
          default: break
          }
          dismiss()
        }.buttonStyle(StudioButton(primary: true)).keyboardShortcut(.defaultAction)
          .disabled(retry && SourceLinks.parse(address).count != 1)
      }.padding(.top, 4)
    }
  }
}
