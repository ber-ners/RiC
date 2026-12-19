import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 自定义 CSV/TSV 列映射 Sheet

struct CSVColumnMappingSheet: View {
  let fileName: String
  let headers: [String]
  let onConfirm: (LexiconColumnMapping) -> Void
  let onCancel: () -> Void

  @Environment(\.learningVisualStyle) private var visualStyle
  @State var wordCol: String = ""
  @State var phoneticCol: String = ""
  @State var posCol: String = ""
  @State var meaningCol: String = ""
  @State var tagsCol: String = ""
  @State var exampleCol: String = ""

  let noneOption = NSLocalizedString("(Not Mapped)", comment: "")

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(String(format: NSLocalizedString("Configure CSV/TSV Column Mapping: %@", comment: ""), String(describing: fileName)))
        .font(.headline)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
      Text("Specify the header column for each study field:")
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: LearningTheme.thinBorderWidth)

      Form {
        Picker("Word Column (Required)", selection: $wordCol) {
          ForEach(headers, id: \.self) { Text($0).tag($0) }
        }
        Picker("Phonetic Column", selection: $phoneticCol) {
          Text(noneOption).tag("")
          ForEach(headers, id: \.self) { Text($0).tag($0) }
        }
        Picker("Part of Speech Column", selection: $posCol) {
          Text(noneOption).tag("")
          ForEach(headers, id: \.self) { Text($0).tag($0) }
        }
        Picker("Definition Column", selection: $meaningCol) {
          Text(noneOption).tag("")
          ForEach(headers, id: \.self) { Text($0).tag($0) }
        }
        Picker("Tag Column", selection: $tagsCol) {
          Text(noneOption).tag("")
          ForEach(headers, id: \.self) { Text($0).tag($0) }
        }
        Picker("Example Column", selection: $exampleCol) {
          Text(noneOption).tag("")
          ForEach(headers, id: \.self) { Text($0).tag($0) }
        }
      }
      .formStyle(.grouped)
      .scrollIndicators(.hidden)

      HStack {
        Spacer()
        Button("Cancel", action: onCancel)
          .buttonStyle(LearningGlassPillButtonStyle())
        Button("Start Import") {
          let mapping = LexiconColumnMapping(
            wordColumn: wordCol,
            phoneticColumn: phoneticCol.isEmpty ? nil : phoneticCol,
            posColumn: posCol.isEmpty ? nil : posCol,
            meaningColumn: meaningCol.isEmpty ? nil : meaningCol,
            fallbackMeaningColumn: nil,
            tagsColumn: tagsCol.isEmpty ? nil : tagsCol,
            exampleColumn: exampleCol.isEmpty ? nil : exampleCol
          )
          onConfirm(mapping)
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle())
        .disabled(wordCol.isEmpty)
      }
    }
    .padding(20)
    .frame(width: 440)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
    .onAppear {
      wordCol = headers.first { ["word", "headword", "term"].contains($0.lowercased()) } ?? headers.first ?? ""
      phoneticCol = headers.first { ["phonetic", "ipa"].contains($0.lowercased()) } ?? ""
      posCol = headers.first { ["pos", "partofspeech"].contains($0.lowercased()) } ?? ""
      meaningCol = headers.first { ["translation", "meaning", "definition", "def"].contains($0.lowercased()) } ?? ""
      tagsCol = headers.first { ["tag", "tags", "level"].contains($0.lowercased()) } ?? ""
      exampleCol = headers.first { ["example", "sentence"].contains($0.lowercased()) } ?? ""
    }
  }
}

#if DEBUG
#Preview(NSLocalizedString("Lexicon Management", comment: "")) {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return LexiconManagementView()
    .frame(width: 820, height: 620)
}
#endif
