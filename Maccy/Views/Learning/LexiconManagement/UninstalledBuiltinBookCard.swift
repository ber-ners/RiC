import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 未安装的内置词库分段占位卡片（与已安装书卡统一悬停动效）

struct UninstalledBuiltinBookCard: View {
  let info: BuiltinLexiconInfo
  let isLoading: Bool
  let isDisabled: Bool
  let onInstall: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isHovered = false

  var headerWatermark: String {
    SplitBookTheme.watermark(for: info.slug) ?? String(info.shortBadge.prefix(2)).uppercased()
  }

  var secondarySubtitle: String {
    info.name
      .replacingOccurrences(of: " (\(info.shortBadge))", with: "")
      .replacingOccurrences(of: "（\(info.shortBadge)）", with: "")
      .trimmingCharacters(in: .whitespaces)
  }

  var body: some View {
    cardContent
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var cardContent: some View {
    VStack(spacing: 0) {
      ZStack {
        LearningTheme.nestedSurfaceFill(for: visualStyle)

        Text(headerWatermark)
          .font(LearningFont.pt76BoldRounded)
          .foregroundStyle(LearningTheme.hairline(for: visualStyle))
          .lineLimit(1)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
          .offset(x: 6, y: 18)

        VStack {
          HStack {
            Text("Not Installed")
              .font(.caption2.weight(.medium))
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .padding(.horizontal, 7)
              .padding(.vertical, 2.5)
              .background(LearningTheme.controlSurfaceFill(for: visualStyle), in: Capsule())
            Spacer()
          }
          .padding(10)
          Spacer()
        }
      }
      .aspectRatio(SplitBookTheme.coverAspectRatio, contentMode: .fit)
      .clipped()

      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 2) {
          Text(info.shortBadge)
            .font(LearningFont.metricMedium)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
          Text(secondarySubtitle)
            .font(.caption)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        HStack(alignment: .center) {
          Text(String(format: NSLocalizedString("About %@ words", comment: ""), String(describing: info.approximateWordCount.formatted())))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.tertiary)
          Spacer()
          if isLoading {
            ProgressView()
              .controlSize(.small)
          } else {
            Button(action: onInstall) {
              Image(systemName: "arrow.down.circle")
                .font(LearningFont.pt16Medium)
                .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)
            .help(String(format: NSLocalizedString("Install “%@”", comment: ""), String(describing: info.shortBadge)))
            .accessibilityLabel(String(format: NSLocalizedString("Install “%@”", comment: ""), String(describing: info.shortBadge)))
          }
        }
      }
      .frame(maxWidth: .infinity, minHeight: SplitBookTheme.footerMinHeight, maxHeight: .infinity, alignment: .topLeading)
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background {
        // 与已安装书卡一致：Margin 静态表面，避免网格滚动时的实时材质采样。
        ZStack {
          Rectangle().fill(LearningTheme.surfaceCardFill(for: visualStyle))
          Rectangle().fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? 0.045 : 0))
        }
      }
      .overlay(alignment: .top) {
        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(height: 0.75)
      }
    }
    .clipShape(splitBookCardShape)
    .overlay(
      splitBookCardShape
        .strokeBorder(
          isHovered
            ? LearningTheme.accentBadgeBorder(for: visualStyle, isHovered: true)
            : LearningTheme.hairline(for: visualStyle),
          style: StrokeStyle(lineWidth: LearningTheme.hairlineWidth, dash: [5, 4])
        )
    )
    .shadow(
      color: LearningTheme.cardShadowColor(for: visualStyle, isHovered: isHovered),
      radius: isHovered ? 8 : 6,
      x: 0,
      y: isHovered ? 3 : 2
    )
    .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
    .onHover { hovering in
      isHovered = hovering
    }
  }
}

