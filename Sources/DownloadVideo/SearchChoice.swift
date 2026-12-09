import SwiftUI

struct ChoiceRow<Value: Hashable>: Identifiable {
  let value: Value
  let title: String
  var detail = ""
  var note = ""
  var id: Value { value }
}

struct SearchList<Value: Hashable>: View {
  let prompt: String
  let rows: [ChoiceRow<Value>]
  var selected: Value? = nil
  var extraTitle: ((String) -> String?)? = nil
  var extraAction: ((String) -> Void)? = nil
  let select: (Value) -> Void
  @ViewState private var query = ""
  @ViewState private var cursor: Value?
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss
  private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var matches: [ChoiceRow<Value>] {
    rows.filter { term.isEmpty || ($0.title + " " + $0.detail).localizedStandardContains(term) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField(prompt, text: $query).textFieldStyle(StudioInput()).focused($focused)
        .onSubmit {
          if let value = cursor ?? matches.first?.value {
            select(value)
          } else if extraTitle?(term) != nil {
            extraAction?(term)
          }
        }
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(matches) { row in
              Button {
                select(row.value)
              } label: {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).lineLimit(1)
                    if !row.detail.isEmpty {
                      Text(row.detail).font(Studio.font(12)).foregroundStyle(.secondary)
                    }
                  }
                  Spacer()
                  if !row.note.isEmpty {
                    Text(row.note).font(Studio.font(12)).foregroundStyle(.secondary)
                  }
                  if row.value == selected {
                    Image(systemName: "checkmark").foregroundStyle(Studio.link)
                  }
                }.padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: 32)
                  .background(
                    cursor == row.value ? Studio.link.opacity(0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 5)
                  )
                  .contentShape(Rectangle())
              }.buttonStyle(.plain).help(row.title).id(row.value)
            }
            if matches.isEmpty { Text("Aucun résultat").foregroundStyle(.secondary).padding(8) }
          }
        }.frame(
          height: min(
            212,
            CGFloat(max(1, matches.count)) * (matches.contains { !$0.detail.isEmpty } ? 48 : 34))
        )
        .onChange(of: cursor) { _, value in if let value { reader.scrollTo(value) } }
      }
      if let title = extraTitle?(term), let extraAction {
        Divider()
        Button {
          extraAction(term)
        } label: {
          Label(title, systemImage: "plus")
        }
        .buttonStyle(StudioButton(primary: false))
      }
    }.padding(12).frame(width: 320).font(Studio.font(14))
      .onAppear { focused = true }.onChange(of: query) { _, _ in cursor = nil }
      .onMoveCommand { direction in
        guard direction == .up || direction == .down, !matches.isEmpty else { return }
        let index = cursor.flatMap { value in matches.firstIndex { $0.value == value } }
        let next =
          direction == .down
          ? min(matches.count - 1, (index ?? -1) + 1) : max(0, (index ?? matches.count) - 1)
        cursor = matches[next].value
      }
      .onExitCommand { dismiss() }
  }
}

struct SearchChoice<Value: Hashable>: View {
  let title: String, icon: String, prompt: String
  let rows: [ChoiceRow<Value>]
  var selected: Value? = nil
  var compact = false
  var onOpen: (() async -> Void)? = nil
  var extraTitle: ((String) -> String?)? = nil
  var extraAction: ((String) -> Void)? = nil
  let select: (Value) -> Void
  @ViewState private var showing = false
  var body: some View {
    ChoiceButton(title: title, icon: icon, compact: compact) { showing = true }
      .accessibilityLabel(prompt).accessibilityValue(title)
      .popover(isPresented: $showing) {
        SearchList(
          prompt: prompt, rows: rows, selected: selected, extraTitle: extraTitle,
          extraAction: { value in
            showing = false
            extraAction?(value)
          }
        ) { value in
          showing = false
          select(value)
        }
        .task { await onOpen?() }
      }
  }
}

struct ValueChoice<Value: Hashable>: View {
  let prompt: String, icon: String
  @Binding var selection: Value
  let values: [Value]
  let name: (Value) -> String
  var body: some View {
    SearchChoice(
      title: name(selection), icon: icon, prompt: prompt,
      rows: values.map { ChoiceRow(value: $0, title: name($0)) }, selected: selection
    ) { selection = $0 }
  }
}

struct ChoiceButton: View {
  let title: String, icon: String
  var compact = false
  let choose: () -> Void
  var body: some View {
    Button(action: choose) {
      let label = HStack(spacing: compact ? 6 : 9) {
        Image(systemName: icon).foregroundStyle(compact ? Color.secondary : Studio.link).frame(
          width: 17)
        Text(title).lineLimit(1).truncationMode(.middle)
        if !compact { Spacer(minLength: 4) }
        Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
      }
      if compact {
        label.padding(.horizontal, 6).frame(height: Studio.controlHeight).contentShape(Rectangle())
      } else {
        label.studioControl()
      }
    }.buttonStyle(.plain).help(title)
  }
}
