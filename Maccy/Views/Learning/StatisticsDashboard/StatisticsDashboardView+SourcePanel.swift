import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  // MARK: - 来源与词库（跟随全局周期）

  /// 来源应用调色板：与全站语义色一致，按排序循环取色。
  static func sourcePalette(for style: LearningVisualStyle) -> [Color] {
    [
      LearningTheme.primaryAccent(for: style),
      LearningTheme.softBlue,
      LearningTheme.amber,
      LearningTheme.indigo,
      LearningTheme.pomodoroGreen,
      LearningTheme.coral,
      LearningTheme.warningOrange,
      LearningTheme.slate
    ]
  }

  var sourceInsightsCard: some View {
    let insights = periodSourceInsights
    let rangeID = "\(periodStart.timeIntervalSinceReferenceDate)-\(periodEnd.timeIntervalSinceReferenceDate)"
    let loadStateID = "\(rangeID)-\(loadedSourceRange == periodRange ? "loaded" : "loading")"

    return elevatedCard(padding: 12) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 1) {
            Text(NSLocalizedString("Sources & Lexicons", comment: ""))
              .font(LearningFont.sectionTitle)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
              .lineLimit(1)
            Text(String(format: NSLocalizedString("Matched %@ · Full sentences %@", comment: ""), String(describing: Self.formatPercent(insights.matchRate)), String(describing: Self.formatPercent(insights.fullSentenceCaptureRate))))
              .font(.caption2.monospacedDigit())
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          Text(periodRangeLabel)
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        }

        if loadedSourceRange != periodRange {
          ProgressView()
            .controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(NSLocalizedString("Loading Study Statistics", comment: ""))
        } else {
          sourceInsightsContent(insights: insights)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .animation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion), value: loadStateID)
    }
  }

  @ViewBuilder
  func sourceInsightsContent(insights: SourceAndTagInsights) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if insights.topSourceApps.isEmpty {
        Text(String(format: NSLocalizedString("%@No captured sources", comment: ""), ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      } else {
        let palette = Self.sourcePalette(for: visualStyle)
        let apps = Array(insights.topSourceApps.prefix(6))
        let totalCount = max(1, apps.reduce(0) { $0 + $1.count })

        // 横向分段分布条：按应用占比切分，圆角细条 + 极细间隙。
        GeometryReader { geo in
          let gap: CGFloat = 2
          let segments = apps.enumerated().map { index, app -> (id: String, color: Color, ratio: CGFloat) in
            (app.id, palette[index % palette.count], CGFloat(app.count) / CGFloat(totalCount))
          }
          let available = max(0, geo.size.width - gap * CGFloat(max(0, segments.count - 1)))
          let rawWidths = segments.map { max(3, available * $0.ratio) }
          let rawTotal = rawWidths.reduce(0, +)
          let scale: CGFloat = rawTotal > available && rawTotal > 0 ? available / rawTotal : 1
          let widths = rawWidths.map { $0 * scale }
          HStack(spacing: gap) {
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
              RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(segment.color.opacity(0.92))
                .frame(width: widths[index])
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 8)
        .clipShape(Capsule())
        .accessibilityHidden(true)

        // 两列列表：应用图标 + 名称与数量同行，最多展示前 6 项。
        LazyVGrid(
          columns: [
            GridItem(.flexible(minimum: 96), spacing: 10, alignment: .leading),
            GridItem(.flexible(minimum: 96), spacing: 10, alignment: .leading)
          ],
          alignment: .leading,
          spacing: 6
        ) {
          ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
            let tint = palette[index % palette.count]
            HStack(alignment: .center, spacing: 6) {
              SourceAppIconView(
                bundleId: app.bundleId,
                appName: app.name,
                size: 15,
                fallbackTint: tint
              )
              Text(app.name)
                .font(.caption.weight(.medium))
                .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
                .lineLimit(1)
                .truncationMode(.tail)
              Spacer(minLength: 2)
              Text("\(app.count) · \(Self.formatPercent(app.ratio))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                .lineLimit(1)
            }
          }
        }
        .padding(.vertical, 1)
      }

      if !insights.topLexiconTags.isEmpty {
        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(height: 0.75)

        VStack(alignment: .leading, spacing: 4) {
          Text(NSLocalizedString("Lexicon Tag", comment: ""))
            .font(.caption.weight(.semibold))
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)

          WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 4) {
            ForEach(Array(insights.topLexiconTags.prefix(6).enumerated()), id: \.element.id) { index, tag in
              lexiconTagPill(tag, isLeading: index == 0)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: 22, alignment: .topLeading)
          .clipped()
        }
      }
    }
  }

  func lexiconTagPill(_ tag: NamedCountInsight, isLeading: Bool) -> some View {
    let tagShape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
    let badgeShape = RoundedRectangle(cornerRadius: LearningTheme.microCornerRadius, style: .continuous)
    let accentForeground = LearningTheme.accentBadgeForeground(for: visualStyle)
    let fill = isLeading
      ? LearningTheme.accentBadgeFill(for: visualStyle)
      : LearningTheme.controlSurfaceFill(for: visualStyle)
    let border = isLeading
      ? LearningTheme.accentBadgeBorder(for: visualStyle)
      : LearningTheme.controlSurfaceBorder(for: visualStyle)
    let countFill = isLeading
      ? accentForeground.opacity(0.16)
      : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.07)

    return HStack(spacing: 5) {
      Text(tag.name)
        .font(.caption2.weight(isLeading ? .semibold : .medium))
        .foregroundStyle(isLeading ? accentForeground : LearningTheme.primaryText(for: visualStyle))
        .lineLimit(1)

      Text("\(tag.count)")
        .font(LearningFont.pt10SemiboldRounded.monospacedDigit())
        .foregroundStyle(isLeading ? accentForeground : .secondary)
        .padding(.horizontal, 4.5)
        .padding(.vertical, 1)
        .background(countFill, in: badgeShape)
    }
    .padding(.leading, 8)
    .padding(.trailing, 4)
    .padding(.vertical, 3.5)
    .background(fill, in: tagShape)
    .overlay(
      tagShape.strokeBorder(border, lineWidth: LearningTheme.thinBorderWidth)
    )
    .fixedSize()
  }
}
