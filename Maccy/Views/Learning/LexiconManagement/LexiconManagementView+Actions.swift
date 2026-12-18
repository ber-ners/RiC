import Defaults
import SwiftUI
import UniformTypeIdentifiers

extension LexiconManagementView {
  // MARK: - Actions

  func enableBuiltin(_ info: BuiltinLexiconInfo) {
    guard loadingBuiltinId == nil, !isImporting else { return }
    loadingBuiltinId = info.id
    errorBanner = nil
    statusBanner = nil
    Task { @MainActor in
      do {
        let result = try await repository.enableBuiltinLexicon(info)
        loadingBuiltinId = nil
        let rematchNote = result.rematchedCount > 0 ? String(format: NSLocalizedString(", and automatically filled in %@ existing words", comment: ""), String(describing: result.rematchedCount)) : ""
        statusBanner = String(format: NSLocalizedString("Installed and enabled “%@”; indexed %@ words%@.", comment: ""), String(describing: info.name), String(describing: result.importedCount.formatted()), String(describing: rematchNote))
      } catch {
        loadingBuiltinId = nil
        errorBanner = error.localizedDescription
      }
    }
  }

  func deleteSource(_ source: LexiconSource) {
    let name = source.name
    let isBuiltin = BuiltinLexiconCatalog.info(for: source.id) != nil
    loadingBuiltinId = source.id
    errorBanner = nil
    statusBanner = nil
    Task { @MainActor in
      defer { loadingBuiltinId = nil }
      do {
        try await repository.deleteLexiconSource(source)
        statusBanner = isBuiltin
          ? String(format: NSLocalizedString("Uninstalled built-in lexicon “%@”. You can reinstall it at any time.", comment: ""), String(describing: name))
          : String(format: NSLocalizedString("Deleted lexicon “%@” and its index entries.", comment: ""), String(describing: name))
      } catch {
        errorBanner = error.localizedDescription
      }
    }
  }

  func chooseAndImportLexiconFile() {
    let panel = NSOpenPanel()
    panel.title = NSLocalizedString("Choose a Local Lexicon File (CSV / TSV / JSON / TXT)", comment: "")
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .json, .plainText]

    guard panel.runModal() == .OK, let url = panel.url else { return }
    handleSelectedImportURL(url)
  }

  func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
    guard !isImporting,
          let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) })
    else {
      return false
    }

    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
      let url: URL?
      if let data = item as? Data {
        url = URL(dataRepresentation: data, relativeTo: nil)
      } else if let directURL = item as? URL {
        url = directURL
      } else {
        url = nil
      }

      guard let fileURL = url else { return }
      Task { @MainActor in
        let ext = fileURL.pathExtension.lowercased()
        guard ["csv", "tsv", "json", "txt"].contains(ext) else {
          errorBanner = String(format: NSLocalizedString("Unsupported file format “.%@”. Import a CSV, TSV, JSON or TXT lexicon file.", comment: ""), String(describing: ext))
          return
        }
        handleSelectedImportURL(fileURL)
      }
    }
    return true
  }

  func handleSelectedImportURL(_ url: URL) {
    errorBanner = nil
    statusBanner = nil

    let ext = url.pathExtension.lowercased()
    if ext == "csv" || ext == "tsv" {
      if let info = try? LexiconImporter.inspectHeaders(at: url), !info.isECDICT, !info.headers.isEmpty {
        pendingCustomImportURL = url
        pendingHeaders = info.headers
        showColumnMappingSheet = true
        return
      }
    }

    startImport(url: url, formatOverride: nil, columnMapping: nil)
  }

  func startImport(url: URL, formatOverride: LexiconFormat?, columnMapping: LexiconColumnMapping?) {
    guard !isImporting, loadingBuiltinId == nil else { return }
    guard repository.canWriteLexicon else {
      errorBanner = NSLocalizedString("The lexicon index is temporarily unavailable; the lexicon cannot be imported.", comment: "")
      return
    }
    isImporting = true
    importingFileName = url.lastPathComponent
    importProgress = LexiconImportProgress(processedRows: 0, importedEntries: 0, estimatedFraction: 0)
    errorBanner = nil
    statusBanner = nil

    let displayName = url.deletingPathExtension().lastPathComponent
    let store = Storage.shared.lexiconStore

    importTask = Task.detached(priority: .userInitiated) {
      let importer = LexiconImporter(store: store, batchSize: 5_000)
      var importedSourceId: UUID?
      do {
        let summary = try await importer.importFile(
          at: url,
          formatOverride: formatOverride,
          columnMapping: columnMapping
        ) { progress in
          Task { @MainActor in
            self.importProgress = progress
          }
        }

        importedSourceId = summary.sourceId
        try Task.checkCancellation()
        let registered = await MainActor.run {
          guard self.repository.registerLexiconSource(
            id: summary.sourceId,
            name: displayName,
            format: summary.detectedFormat,
            entryCount: summary.importedCount
          ) != nil else { return false }

          self.isImporting = false
          self.importingFileName = nil
          self.importProgress = nil
          self.statusBanner = String(format: NSLocalizedString("Successfully imported “%@”; indexed %@ entries.", comment: ""), String(describing: displayName), String(describing: summary.importedCount.formatted()))
          return true
        }
        guard registered else {
          try await store.deleteEntries(forSourceId: summary.sourceId)
          throw CocoaError(.fileWriteUnknown)
        }
      } catch is CancellationError {
        let cleanupError: String?
        do {
          if let importedSourceId { try await store.deleteEntries(forSourceId: importedSourceId) }
          cleanupError = nil
        } catch {
          cleanupError = error.localizedDescription
        }
        await MainActor.run {
          self.isImporting = false
          self.importingFileName = nil
          self.importProgress = nil
          if let cleanupError {
            self.errorBanner = String(format: NSLocalizedString("Import cancelled, but the unfinished index could not be cleaned up. %@", comment: ""), String(describing: cleanupError))
          } else {
            self.statusBanner = String(format: NSLocalizedString("Cancelled import of “%@”.", comment: ""), String(describing: displayName))
          }
        }
      } catch {
        await MainActor.run {
          self.isImporting = false
          self.importingFileName = nil
          self.importProgress = nil
          self.errorBanner = error.localizedDescription
        }
      }
    }
  }

  func rematchAllUnmatched() {
    isRematching = true
    statusBanner = nil
    errorBanner = nil
    Task { @MainActor in
      let count = await repository.rematchAllUnmatchedVocabularies()
      isRematching = false
      statusBanner = count > 0
        ? String(format: NSLocalizedString("Rematch complete: lexicon definitions filled in for %@ previously unmatched words.", comment: ""), String(describing: count))
        : NSLocalizedString("Rematch complete: no new matching entries.", comment: "")
    }
  }
}

