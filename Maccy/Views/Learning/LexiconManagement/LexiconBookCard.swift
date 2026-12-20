import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 液态玻璃分段卡片书主题

struct SplitBookTheme {
  // 书封区域固定宽高比，卡片其余部分随网格列宽自适应排布，不做整卡缩放。
  static let coverAspectRatio: CGFloat = 204.0 / 112.0
  // 下半部分信息区统一最小高度，确保同一行内无论有无副标题或 ECDICT 更新提示，所有书卡底边完全齐平。
  static let footerMinHeight: CGFloat = 96

  let top: Color
  let bottom: Color

  static func watermark(for builtinSlug: String?) -> String? {
    switch builtinSlug {
    case "cet4": return "04"
    case "cet6": return "06"
    case "ky": return "KY"
    case "ielts": return "IE"
    case "toefl": return "TF"
    case "gre": return "GR"
    case "oxford3000": return "OX"
    case "collins": return "C★"
    case "freq10k": return "10K"
    case "medical": return "MD"
    case "cs": return "CS"
    case "gk": return "GK"
    case "zk": return "ZK"
    default: return nil
    }
  }

  static func theme(for sourceId: UUID, builtinSlug: String?, visualStyle: LearningVisualStyle) -> SplitBookTheme {
    switch builtinSlug {
    case "cet4":
      return SplitBookTheme(
        top: Color(red: 0.28, green: 0.64, blue: 0.82).opacity(0.86),
        bottom: Color(red: 0.14, green: 0.34, blue: 0.54).opacity(0.92)
      )
    case "cet6":
      return SplitBookTheme(
        top: LearningTheme.softBlue.opacity(0.88),
        bottom: LearningTheme.slate.opacity(0.88)
      )
    case "ky":
      return SplitBookTheme(
        top: LearningTheme.warningOrange.opacity(0.86),
        bottom: Color(red: 0.68, green: 0.34, blue: 0.22).opacity(0.92)
      )
    case "ielts":
      return SplitBookTheme(
        top: LearningTheme.primaryAccent(for: visualStyle).opacity(0.82),
        bottom: LearningTheme.prefersLightBackdropText(for: visualStyle)
          ? LearningTheme.deepJade.opacity(0.92)
          : LearningTheme.darkAccent.opacity(0.55)
      )
    case "toefl":
      return SplitBookTheme(
        top: LearningTheme.indigo.opacity(0.86),
        bottom: Color(red: 0.28, green: 0.24, blue: 0.58).opacity(0.94)
      )
    case "gre":
      return SplitBookTheme(
        top: LearningTheme.coral.opacity(0.84),
        bottom: Color(red: 0.48, green: 0.18, blue: 0.28).opacity(0.94)
      )
    case "oxford3000":
      return SplitBookTheme(
        top: Color(red: 0.18, green: 0.62, blue: 0.58).opacity(0.86),
        bottom: Color(red: 0.10, green: 0.34, blue: 0.36).opacity(0.94)
      )
    case "collins":
      return SplitBookTheme(
        top: Color(red: 0.86, green: 0.66, blue: 0.24).opacity(0.86),
        bottom: Color(red: 0.54, green: 0.36, blue: 0.14).opacity(0.94)
      )
    case "freq10k":
      return SplitBookTheme(
        top: Color(red: 0.20, green: 0.50, blue: 0.84).opacity(0.86),
        bottom: Color(red: 0.10, green: 0.24, blue: 0.50).opacity(0.94)
      )
    case "medical":
      return SplitBookTheme(
        top: Color(red: 0.82, green: 0.32, blue: 0.42).opacity(0.86),
        bottom: Color(red: 0.46, green: 0.16, blue: 0.26).opacity(0.94)
      )
    case "cs":
      return SplitBookTheme(
        top: Color(red: 0.32, green: 0.44, blue: 0.72).opacity(0.86),
        bottom: Color(red: 0.14, green: 0.20, blue: 0.36).opacity(0.94)
      )
    case "gk":
      return SplitBookTheme(
        top: Color(red: 0.66, green: 0.44, blue: 0.78).opacity(0.84),
        bottom: Color(red: 0.38, green: 0.22, blue: 0.52).opacity(0.92)
      )
    case "zk":
      return SplitBookTheme(
        top: Color(red: 0.34, green: 0.68, blue: 0.52).opacity(0.84),
        bottom: Color(red: 0.16, green: 0.40, blue: 0.32).opacity(0.92)
      )
    default:
      let presets: [SplitBookTheme] = [
        SplitBookTheme(
          top: LearningTheme.indigo.opacity(0.82),
          bottom: LearningTheme.indigo.opacity(0.96)
        ),
        SplitBookTheme(
          top: LearningTheme.warningOrange.opacity(0.82),
          bottom: LearningTheme.coral.opacity(0.85)
        ),
        SplitBookTheme(
          top: Color(red: 0.72, green: 0.50, blue: 0.66).opacity(0.84),
          bottom: Color(red: 0.58, green: 0.38, blue: 0.54).opacity(0.92)
        ),
        SplitBookTheme(
          top: LearningTheme.softBlue.opacity(0.78),
          bottom: LearningTheme.primaryAccent(for: visualStyle).opacity(0.82)
        )
      ]
      let idx = abs(sourceId.uuidString.hashValue) % presets.count
      return presets[idx]
    }
  }
}

let splitBookCardShape = RoundedRectangle(cornerRadius: LearningTheme.bookCornerRadius, style: .continuous)

// MARK: - 已安装词库分段卡片书

struct LexiconBookCard: View {
  let index: Int
  let totalCount: Int
  let source: LexiconSource
  let builtinInfo: BuiltinLexiconInfo?
  let isDailyWordbook: Bool
  let isBusy: Bool
  let onToggle: () -> Void
  let onSetDailyWordbook: () -> Void
  let onStartWordbook: (() -> Void)?
  let onMovePrevious: () -> Void
  let onMoveNext: () -> Void
  let onRequestDelete: () -> Void
  let onUpdateBuiltin: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isHovered = false

  var theme: SplitBookTheme {
    SplitBookTheme.theme(for: source.id, builtinSlug: builtinInfo?.slug, visualStyle: visualStyle)
  }

  var headerWatermark: String {
    if let watermark = SplitBookTheme.watermark(for: builtinInfo?.slug) {
      return watermark
    }
    let letters = source.name.filter { $0.isLetter || $0.isNumber }.prefix(2)
    if !letters.isEmpty { return String(letters).uppercased() }
    return String(source.resolvedFormat.displayName.prefix(2)).uppercased()
  }

  var primaryTitle: String {
    builtinInfo?.shortBadge ?? source.name
  }

  var secondarySubtitle: String? {
    guard let badge = builtinInfo?.shortBadge else { return nil }
    let cleaned = source.name
      .replacingOccurrences(of: " (\(badge))", with: "")
      .replacingOccurrences(of: "（\(badge)）", with: "")
      .trimmingCharacters(in: .whitespaces)
    return cleaned.isEmpty ? nil : cleaned
  }

  var body: some View {
    cardContent
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .marginHoverTiltLight(
        maxTiltDegrees: 2.8,
        cornerRadius: LearningTheme.bookCornerRadius
      )
  }

  private var cardContent: some View {
    VStack(spacing: 0) {
      // 上半部分：半透明柔和渐变玻璃书封 + 隐约书脊高光 + 裁切大字水印
      ZStack {
        LinearGradient(
          colors: [theme.top, theme.bottom],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )

        // 左侧轻微书脊折光
        HStack {
          LinearGradient(
            colors: [Color.white.opacity(0.24), Color.clear],
            startPoint: .leading,
            endPoint: .trailing
          )
          .frame(width: 14)
          Spacer()
        }
        .allowsHitTesting(false)

        // 裁切大字水印
        Text(headerWatermark)
          .font(LearningFont.pt76BoldRounded)
          .foregroundStyle(.white.opacity(0.22))
          .lineLimit(1)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
          .offset(x: 6, y: 18)
          .allowsHitTesting(false)

        // 顶部轻操作条：左侧序号，右侧悬停显露排序与删除
        VStack {
          HStack(spacing: 4) {
            if isDailyWordbook {
              Text("Daily Wordbook")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(LearningTheme.primaryAccent(for: visualStyle).opacity(0.9), in: Capsule())
            } else {
              Text("#\(index + 1)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.95))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.black.opacity(0.16), in: Capsule())
            }

            Spacer()

            if isHovered {
              HStack(spacing: 2) {
                if totalCount > 1 {
                  Button(action: onMovePrevious) {
                    Image(systemName: "chevron.left")
                      .font(LearningFont.pt10Semibold)
                      .foregroundStyle(.white)
                      .frame(width: 20, height: 20)
                  }
                  .buttonStyle(.plain)
                  .disabled(index == 0 || isBusy)
                  .opacity(index == 0 ? 0.35 : 1)
                  .accessibilityLabel("Raise Match Priority")

                  Button(action: onMoveNext) {
                    Image(systemName: "chevron.right")
                      .font(LearningFont.pt10Semibold)
                      .foregroundStyle(.white)
                      .frame(width: 20, height: 20)
                  }
                  .buttonStyle(.plain)
                  .disabled(index == totalCount - 1 || isBusy)
                  .opacity(index == totalCount - 1 ? 0.35 : 1)
                  .accessibilityLabel("Lower Match Priority")
                }

                Button(role: .destructive, action: onRequestDelete) {
                  Image(systemName: "trash")
                    .font(LearningFont.pt10Semibold)
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityLabel(builtinInfo != nil ? "Uninstall Built-in Lexicon" : "Delete Lexicon")
              }
              .padding(.horizontal, 4)
              .padding(.vertical, 2)
              .background(Color.black.opacity(0.20), in: Capsule())
              .transition(.opacity)
            }
          }
          .padding(10)

          Spacer()
        }
      }
      .aspectRatio(SplitBookTheme.coverAspectRatio, contentMode: .fit)
      .clipped()
      .saturation(source.isEnabled || isDailyWordbook ? 1.0 : 0.15)
      .opacity(source.isEnabled || isDailyWordbook ? 1.0 : 0.72)

      // 下半部分：液态磨砂卡片区（标题 + 词数 + 内嵌开关，统一最小高度与底部对齐）
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(primaryTitle)
              .font(LearningFont.metricMedium)
              .foregroundStyle(source.isEnabled || isDailyWordbook ? LearningTheme.primaryText(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
            Spacer(minLength: 0)
            Text(source.entryCount.formatted())
              .font(.caption2.monospacedDigit())
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .accessibilityLabel(String(format: NSLocalizedString("%@ entries", comment: ""), String(describing: source.entryCount.formatted())))
          }

          if let secondarySubtitle {
            Text(secondarySubtitle)
              .font(.caption)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
          }

          if builtinInfo != nil && source.resolvedFormat != .ecdictCSV {
            Button("Update to the ECDICT Lexicon", action: onUpdateBuiltin)
              .buttonStyle(.link)
              .font(.caption)
              .lineLimit(1)
              .disabled(isBusy)
          }
        }

        Spacer(minLength: 8)

        HStack(alignment: .center, spacing: 6) {
          if isDailyWordbook, let onStartWordbook {
            Button("Start Learning", action: onStartWordbook)
              .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.primaryAccent(for: visualStyle)))
          } else if !isDailyWordbook {
            Button("Set as Wordbook", action: onSetDailyWordbook)
              .buttonStyle(LearningGlassPillButtonStyle())
              .disabled(isBusy)
              .help("Set as Daily Wordbook")
          }

          Spacer(minLength: 4)

          Text("Look Up")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)

          Toggle("", isOn: Binding(
            get: { source.isEnabled },
            set: { newValue in
              if newValue != source.isEnabled {
                onToggle()
              }
            }
          ))
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.mini)
          .tint(LearningTheme.primaryAccent(for: visualStyle))
          .disabled(isBusy)
          .accessibilityLabel("Used for word lookup and definition matching")
          .help("Used for word lookup and definition matching")
        }
      }
      .frame(maxWidth: .infinity, minHeight: SplitBookTheme.footerMinHeight, maxHeight: .infinity, alignment: .topLeading)
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .background {
        // 书架是 LazyVGrid：使用 Margin 静态表面，hover 仅叠加极轻嵌套提亮，避免实时材质采样。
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
          isDailyWordbook
            ? AnyShapeStyle(LearningTheme.primaryAccent(for: visualStyle).opacity(isHovered ? 0.78 : 0.6))
            : AnyShapeStyle(LearningTheme.cardRimGradient(for: visualStyle, isHovered: isHovered)),
          lineWidth: isDailyWordbook ? 1.2 : LearningTheme.hairlineWidth
        )
    )
    .shadow(
      color: LearningTheme.cardShadowColor(for: visualStyle, isHovered: isHovered),
      radius: 7,
      x: 0,
      y: 2
    )
    .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
    .onHover { hovering in
      isHovered = hovering
    }
  }
}

