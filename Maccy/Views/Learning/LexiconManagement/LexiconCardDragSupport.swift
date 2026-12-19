import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 书架卡片拖拽排序支持

struct LexiconCardDragModifier: ViewModifier {
  static let installedType = UTType(exportedAs: "com.lexicontext.app.installed-lexicon-reorder")
  static let uninstalledType = UTType(exportedAs: "com.lexicontext.app.uninstalled-lexicon-reorder")

  let id: UUID
  let contentType: UTType
  let isEnabled: Bool
  let onDropCard: @MainActor (UUID) -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isTargeted = false

  @ViewBuilder
  func body(content: Content) -> some View {
    if isEnabled {
      dragSource(content)
        .overlay {
          if isTargeted {
            splitBookCardShape
              .fill(LearningTheme.accentBadgeFill(for: visualStyle, isHovered: true))
              .overlay(
                splitBookCardShape
                  .strokeBorder(
                    LearningTheme.accentBadgeBorder(for: visualStyle, isHovered: true),
                    lineWidth: 2
                  )
              )
              .allowsHitTesting(false)
          }
        }
        .animation(LearningMotion.resolve(LearningMotion.drop, reduceMotion: reduceMotion), value: isTargeted)
        .onDrop(
          of: [contentType],
          delegate: LexiconCardDropDelegate(
            contentType: contentType,
            isTargeted: $isTargeted,
            onDropCard: onDropCard
          )
        )
    } else {
      content
    }
  }

  @ViewBuilder
  func dragSource(_ content: Content) -> some View {
    let source = content.onDrag(makeItemProvider) {
      Image(systemName: "line.3.horizontal")
        .font(LearningFont.pt14Semibold)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .frame(width: 32, height: 32)
        .background(LearningTheme.surfaceCardFill(for: visualStyle), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
          RoundedRectangle(cornerRadius: 8)
            .strokeBorder(LearningTheme.hairline(for: visualStyle, elevated: true), lineWidth: LearningTheme.thinBorderWidth)
        )
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 8))
    }
    if #available(macOS 26.0, *) {
      source.dragConfiguration(
        DragConfiguration(
          operationsWithinApp: .init(allowCopy: false, allowMove: true),
          operationsOutsideApp: .init(allowCopy: false, allowMove: false)
        )
      )
    } else {
      source
    }
  }

  func makeItemProvider() -> NSItemProvider {
    let provider = NSItemProvider()
    let data = Data(id.uuidString.utf8)
    provider.registerDataRepresentation(
      forTypeIdentifier: contentType.identifier,
      visibility: .ownProcess
    ) { completion in
      completion(data, nil)
      return nil
    }
    return provider
  }
}

struct LexiconCardDropDelegate: DropDelegate {
  let contentType: UTType
  @Binding var isTargeted: Bool
  let onDropCard: @MainActor (UUID) -> Void

  func dropEntered(info: DropInfo) {
    isTargeted = true
  }

  func dropExited(info: DropInfo) {
    isTargeted = false
  }

  func dropUpdated(info: DropInfo) -> DropProposal? {
    DropProposal(operation: .move)
  }

  func performDrop(info: DropInfo) -> Bool {
    isTargeted = false
    guard let provider = info.itemProviders(for: [contentType]).first else { return false }
    _ = provider.loadDataRepresentation(for: contentType) { data, _ in
      guard let data,
            let payload = String(data: data, encoding: .utf8),
            let id = UUID(uuidString: payload) else { return }
      Task { @MainActor in
        onDropCard(id)
      }
    }
    return true
  }
}

