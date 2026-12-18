import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Draggable Split Column Container & Divider

struct VocabularySplitContainer<Left: View, Right: View>: View {
  let left: Left
  let right: Right

  @State var listColumnWidth: CGFloat = 330

  init(@ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) {
    self.left = left()
    self.right = right()
  }

  var body: some View {
    GeometryReader { proxy in
      let maxAllowedListWidth = max(265, min(440, proxy.size.width * 0.44))
      let clampedListWidth = min(max(listColumnWidth, 265), maxAllowedListWidth)

      HStack(spacing: 0) {
        left
          .frame(width: clampedListWidth)
          .frame(maxHeight: .infinity)

        SplitColumnDivider(
          width: $listColumnWidth,
          minWidth: 265,
          maxWidth: maxAllowedListWidth,
          defaultWidth: 330
        )

        right
          .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
}

struct SplitColumnDivider: View {
  @Binding var width: CGFloat
  let minWidth: CGFloat
  let maxWidth: CGFloat
  let defaultWidth: CGFloat

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var dragStartWidth: CGFloat?
  @State var isHovering: Bool = false

  private var dividerColor: Color {
    if dragStartWidth != nil {
      return LearningTheme.sectionAccent(for: visualStyle).opacity(0.38)
    }
    if isHovering {
      return LearningTheme.sectionAccent(for: visualStyle).opacity(0.20)
    }
    // 默认几乎不可见，仅保留极微弱过渡提示，由两栏背景明度差完成分区。
    return LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035)
  }

  var body: some View {
    ZStack {
      Rectangle()
        .fill(dividerColor)
        .frame(width: 1)
        .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovering)
        .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: dragStartWidth != nil)
    }
    .frame(width: 7)
    .contentShape(Rectangle())
    .onHover { hovering in
      guard hovering != isHovering else { return }
      isHovering = hovering
      if hovering {
        NSCursor.resizeLeftRight.push()
      } else {
        NSCursor.pop()
      }
    }
    .onDisappear {
      if isHovering {
        isHovering = false
        NSCursor.pop()
      }
    }
    .gesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { value in
          let base = dragStartWidth ?? width
          if dragStartWidth == nil {
            dragStartWidth = base
          }
          let proposed = base + value.translation.width
          let clamped = min(max(proposed, minWidth), maxWidth)
          guard clamped != width else { return }
          var transaction = Transaction()
          transaction.animation = nil
          withTransaction(transaction) {
            width = clamped
          }
        }
        .onEnded { _ in
          dragStartWidth = nil
        }
    )
    .onTapGesture(count: 2) {
      withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
        width = min(max(defaultWidth, minWidth), maxWidth)
      }
    }
  }
}

