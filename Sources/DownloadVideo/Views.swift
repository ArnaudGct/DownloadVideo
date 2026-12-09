import AppKit
import SwiftUI

struct DirectoryButton: View {
  var path: String
  var choose: () -> Void
  var body: some View {
    Button(action: choose) {
      HStack(spacing: 9) {
        Image(systemName: "externaldrive").foregroundStyle(Studio.link).frame(width: 17)
        Text(path).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 0)
      }.studioControl()
    }.buttonStyle(.plain).help(path).accessibilityLabel("Choisir la destination")
      .accessibilityValue(path)
  }
}
struct DownloadView: View {
  @ObservedObject var model: Workspace
  let show: (Sheet) -> Void
  var body: some View {
    VStack(spacing: 0) {
      PageBar(title: "Télécharger") { EmptyView() }
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          VStack(alignment: .leading, spacing: 6) {
            FieldLabel("Destination")
            DirectoryButton(path: model.preferences.directory) {
              if let folder = model.chooseFolder(model.preferences.directory) {
                model.preferences.directory = folder
                model.save()
              }
            }
          }
          VStack(alignment: .leading, spacing: 8) {
            Text("Sources").font(Studio.font(15, .semibold))
            ZStack(alignment: .topLeading) {
              RoundedRectangle(cornerRadius: 6).fill(Studio.panel)
              SourceEditor(text: model.draft.text, change: model.updateDraft, submit: model.launch)
              if model.draft.text.isEmpty {
                Text("Colle un lien ou un passage de script…").foregroundStyle(.secondary)
                  .padding(.leading, 13).padding(.top, 9).allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
            }.frame(height: 72).overlay(
              RoundedRectangle(cornerRadius: 6).strokeBorder(Studio.line).allowsHitTesting(false))
            if model.links.count > 1 {
              BatchView(model: model, show: show)
            } else if !model.metadata.isEmpty {
              Text(model.metadata).font(Studio.font(13)).foregroundStyle(.secondary).textSelection(
                .enabled)
            }
            if model.links.contains(where: { $0.contains("list=") || $0.contains("/playlist") }) {
              Text(
                "Une vidéo par lien. Pour une playlist seule, le premier élément sera téléchargé."
              )
              .font(Studio.font(12)).foregroundStyle(.secondary)
            }
          }
          OutputControls(
            options: Binding(get: { model.visibleOptions }, set: model.changeVisibleOptions))
          Button {
            model.launch()
          } label: {
            Label(
              model.links.count > 1 ? "Télécharger (\(model.selected.count))" : "Télécharger",
              systemImage: "arrow.down.to.line")
          }
          .buttonStyle(StudioButton(primary: true)).disabled(
            model.selected.isEmpty || model.upgradingEngines)
          Divider()
          VStack(alignment: .leading, spacing: 10) {
            Text("Opérations récentes").font(Studio.font(15, .semibold))
            OperationList(
              model: model, items: model.recent, show: show, empty: "Aucun téléchargement en cours."
            )
          }
        }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 32)
      }
    }.font(Studio.font(14))
  }
}
private struct BatchView: View {
  @ObservedObject var model: Workspace
  let show: (Sheet) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 9) {
        MixedCheck(
          included: model.selected.count, total: model.links.count,
          title: "Inclure toutes les sources", toggle: model.toggleAll)
        Text("\(model.selected.count) sur \(model.links.count) sources").font(
          Studio.font(13, .medium))
        Spacer()
      }.padding(.horizontal, 10).frame(height: 30).background(Studio.settingsPanel)
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(model.links, id: \.self) { url in
            HStack(spacing: 9) {
              MixedCheck(
                included: model.draft.rows[url]?.selected == false ? 0 : 1, total: 1,
                title: "Inclure " + url
              ) { model.toggle(url) }
              Button {
                show(.source(url))
              } label: {
                HStack {
                  Text(url).lineLimit(1).truncationMode(.middle)
                  Spacer()
                  Text(model.draft.rows[url]?.options?.label ?? "Options…").font(Studio.font(12))
                    .foregroundStyle(.secondary)
                }.contentShape(Rectangle())
              }.buttonStyle(.plain).help(url).accessibilityLabel("Options de " + url)
            }.padding(.horizontal, 10).frame(height: 30)
          }
        }
      }.frame(height: CGFloat(min(4, model.links.count)) * 30)
    }.overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Studio.line).allowsHitTesting(false))
  }
}
struct MixedCheck: View {
  let included: Int, total: Int, title: String
  let toggle: () -> Void
  var body: some View {
    let allIncluded = Binding(get: { included == total }, set: { _ in toggle() })
    let anyIncluded = Binding<Bool>.constant(included > 0)
    Toggle(title, sources: [allIncluded, anyIncluded], isOn: \.self)
      .labelsHidden().toggleStyle(.checkbox).frame(width: 18)
      .help(title)

  }
}
struct HistoryView: View {
  @ObservedObject var model: Workspace
  let show: (Sheet) -> Void
  var body: some View {
    VStack(spacing: 0) {
      PageBar(title: "Historique") {
        Spacer()
        Button("Effacer l’historique…") { show(.clear) }.buttonStyle(StudioButton(primary: false))
          .disabled(!model.operations.contains { !$0.active })
      }
      ScrollView {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          OperationList(
            model: model, items: model.operations.sorted {
              ($0.completed ?? $0.created ?? 0) > ($1.completed ?? $1.created ?? 0)
            }, show: show,
            empty: model.preferences.keep
              ? "Aucun téléchargement enregistré." : "La conservation de l’historique est désactivée.",
            now: context.date
          )
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(
          .vertical, 18)
      }
    }.font(Studio.font(14))
  }
}
struct OperationList: View {
  @ObservedObject var model: Workspace
  var items: [Operation], show: (Sheet) -> Void, empty: String
  var now: Date?
  private var sections: [(name: String, rows: [Operation])] {
    guard let now else { return [("", items)] }
    let groups = Dictionary(grouping: items) { $0.section(at: now) }
    return ["En cours", "Dernière heure", "Aujourd’hui", "Hier", "7 derniers jours", "Plus anciens", "Sans date"]
      .compactMap { name in groups[name].map { (name, $0) } }
  }
  var body: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      if let pause = model.youtubePause {
        VStack(alignment: .leading, spacing: 6) {
          if let until = pause.until {
            Text("Limite temporaire de YouTube").font(Studio.font(14, .medium))
            Text("Reprise automatique " + until.formatted(date: .abbreviated, time: .shortened) + ".")
          } else {
            Text("YouTube demande une vérification humaine.").font(Studio.font(14, .medium))
            Text("Ouvre YouTube dans ton navigateur, puis reprends la file après la vérification.")
            HStack {
              if let browser = YouTubeBrowser(rawValue: model.preferences.youtubeBrowser ?? "") {
                Button("Ouvrir " + browser.app.name) {
                  Task {
                    do { try await browser.openSession() }
                    catch { model.notice = error.localizedDescription }
                  }
                }
              }
              Button("Reprendre la file YouTube") { model.resumeAfterVerification() }
            }.buttonStyle(StudioButton(primary: false))
          }
        }.padding(.vertical, 8)
      }
      if items.isEmpty { Text(empty).foregroundStyle(.secondary).padding(.vertical, 10) }
      ForEach(sections, id: \.name) { group in
        if !group.name.isEmpty {
          Text(group.name).font(Studio.font(15, .semibold)).padding(.top, 14).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
        }
        ForEach(group.rows) { op in
          HStack(spacing: 12) {
            if op.state == "done", op.available != false, !model.isMoving(op), let media = op.result {
              MediaDragHandle(media: media, title: op.label,
                reveal: { Task { await model.reveal(op) } },
                missing: { model.missingDragFile(op.id, media: media) },
                delivered: { model.setDrop($0, for: op.id, media: media) })
            }
            VStack(alignment: .leading, spacing: 4) {
              Text(op.label).font(Studio.font(14, .medium)).lineLimit(1).help(op.label)
              HStack(spacing: 6) {
                Circle().fill(
                  op.state == "error" || op.available == false
                    ? Color.orange : op.state == "done" ? .green : Studio.link
                ).frame(width: 6, height: 6)
                Text(model.isMoving(op) ? "Déplacement en cours…" : op.status)
                if op.state == "done", let media = op.result { Text(media.summary) }
              }.font(Studio.font(12)).foregroundStyle(.secondary)
              if let date = op.dateText, !op.active {
                Text(date).font(Studio.font(12)).foregroundStyle(.secondary)
              }
              if let details = model.transferDetails[op.id], !details.isEmpty {
                Text(details).font(Studio.font(12)).foregroundStyle(.secondary).lineLimit(1)
              }
              if let drop = op.result?.drop {
                Label(drop.label, systemImage: "checkmark.circle.fill")
                  .font(Studio.font(12, .medium)).foregroundStyle(Studio.link)
                  .lineLimit(1).help(drop.label + " · " + drop.date.formatted(date: .abbreviated, time: .shortened))
              }
              if let p = model.progress[op.id], op.active {
                if !p.summary.isEmpty {
                  Text(p.summary).font(Studio.font(12)).foregroundStyle(.secondary)
                }
                if let f = p.fraction {
                  ProgressView(value: f).tint(Studio.primary).frame(maxWidth: 200)
                }
              }
              if op.state == "running", model.progress[op.id]?.fraction == nil {
                ProgressView().progressViewStyle(.linear).tint(Studio.primary).frame(maxWidth: 200)
              }
              if op.state == "error" {
                Text(op.url).lineLimit(1).truncationMode(.middle).help(op.url)
                Text(op.error?.message ?? "Vérifie le lien.").foregroundStyle(.secondary)
              }
            }
            Spacer(minLength: 4)
            if model.isMoving(op) {
              ProgressView().controlSize(.small)
            } else if op.active {
              Button("Arrêter") { model.cancel(op) }
            } else if op.state == "done" && op.available != false {
              Button("Afficher dans le Finder") { Task { await model.reveal(op) } }
            } else {
              Button("Réessayer") { model.retry(op.id) }
              Button("Corriger…") { show(.retry(op)) }
            }
            Menu {
              if op.state == "done", op.available != false, op.result != nil {
                Button("Modifier l’emplacement…") { Task { await model.changeLocation(op) } }
              }
              Button("Détails du téléchargement…") { show(.details(op)) }
              if let media = op.result, let drop = media.drop {
                Button(drop.clearLabel) {
                  model.setDrop(nil, for: op.id, media: media)
                }
              }
            } label: {
              Image(systemName: "ellipsis")
            }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(StudioButton(primary: false)).fixedSize()
              .disabled(model.isMoving(op))
              .accessibilityLabel("Actions de " + op.label).help("Actions du téléchargement")
          }.buttonStyle(StudioButton(primary: false)).padding(.vertical, 10)
          .task(id: op.available) { await model.fillDetails(op) }
          .contextMenu {
            if let media = op.result, let drop = media.drop {
              Button(drop.clearLabel) { model.setDrop(nil, for: op.id, media: media) }
            }
          }
          Divider()
        }
      }
    }
  }
}
