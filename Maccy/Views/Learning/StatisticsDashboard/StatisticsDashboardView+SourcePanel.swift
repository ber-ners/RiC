import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  var sourceInsightsCard: some View {
    let insights = dailySourceInsights
    let displayDate = sourceInsightsDate

    return elevatedCard(padding: 16) {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 3) {
            Text("Sources & Lexicons")
              .font(.headline)
              .lineLimit(1)
            Text(String(format: "Matched %@ · Full sentences %@", String(describing: formatPercent(insights.matchRate)), String(describing: formatPercent(insights.fullSentenceCaptureRate))))
              .font(.caption2.monospacedDigit())
              .foregroundStyle(.secondary)
              .contentTransition(.numericText())
          }
          Spacer(minLength: 4)
          sourceInsightsDaySwitcher
        }

        ZStack(alignment: .topLeading) {
          sourceInsightsContent(insights: insights, date: displayDate)
            .fixedSize(horizontal: false, vertical: true)
            .background(
              GeometryReader { proxy in
                Color.clear.preference(
                  key: SourceContentHeightKey.self,
                  value: [displayDate: proxy.size.height]
                )
              }
            )
            .id(displayDate)
            .transition(
              DirectionalSlideTransition(
                distance: 22,
                reduceMotion: reduceMotion,
                directionProvider: { sourceDirectionRef.direction }
              )
            )
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: sourceContentHeight, alignment: .topLeading)
        .clipped()
        .onPreferenceChange(SourceContentHeightKey.self) { heights in
          guard let measured = heights[sourceInsightsDate], measured > 0 else { return }
          if sourceContentHeight == nil || lastMeasuredSourceDate == sourceInsightsDate {
            sourceContentHeight = measured
            lastMeasuredSourceDate = sourceInsightsDate
          } else {
            lastMeasuredSourceDate = sourceInsightsDate
            withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
              sourceContentHeight = measured
            }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder
  func sourceInsightsContent(insights: SourceAndTagInsights, date: Date) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if insights.topSourceApps.isEmpty {
        Text(String(format: "%@No captured sources", String(describing: dashboardDayLabel(for: date))))
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
      } else {
        let maxCount = max(1, insights.topSourceApps.map(\.count).max() ?? 1)
        let barColor = LearningTheme.primaryAccent(for: visualStyle)
        VStack(alignment: .leading, spacing: 10) {
          ForEach(insights.topSourceApps) { app in
            VStack(alignment: .leading, spacing: 5) {
              HStack(alignment: .center, spacing: 6) {
                SourceAppIconView(
                  bundleId: app.bundleId,
                  appName: app.name,
                  size: 15,
                  fallbackTint: barColor
                )
                Text(app.name)
                  .font(.caption.weight(.medium))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                  .truncationMode(.tail)
                Spacer(minLength: 8)
                Text("\(app.count) (\(formatPercent(app.ratio)))")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(.secondary)
                  .contentTransition(.numericText())
                  .lineLimit(1)
              }

              GeometryReader { geo in
                let ratio = CGFloat(app.count) / CGFloat(maxCount)
                ZStack(alignment: .leading) {
                  Capsule()
                    .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.07))
                  Capsule()
                    .fill(
                      LinearGradient(
                        colors: [barColor.opacity(0.82), barColor],
                        startPoint: .leading,
                        endPoint: .trailing
                      )
                    )
                    .frame(width: max(6, geo.size.width * ratio))
                    .animation(LearningMotion.resolve(LearningMotion.progress, reduceMotion: reduceMotion), value: ratio)
                }
              }
              .frame(height: 6)
            }
          }
        }
        .padding(.vertical, 2)
      }

      if !insights.topLexiconTags.isEmpty {
        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(height: 0.75)

        VStack(alignment: .leading, spacing: 8) {
          Text("Lexicon Tag")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)

          WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(insights.topLexiconTags.enumerated()), id: \.element.id) { index, tag in
              lexiconTagPill(tag, isLeading: index == 0)
            }
          }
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

      Text("\(tag.count)")
        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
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

  var sourceInsightsDaySwitcher: some View {
    let todayStart = calendar.startOfDay(for: .now)
    let isToday = calendar.isDateInToday(sourceInsightsDate)
    let canGoNext = calendar.startOfDay(for: sourceInsightsDate) < todayStart

    return HStack(spacing: 4) {
      DayChevronButton(
        systemImage: "chevron.left",
        accessibilityLabel: NSLocalizedString("Previous Day", comment: ""),
        isEnabled: true
      ) {
        if let prev = calendar.date(byAdding: .day, value: -1, to: sourceInsightsDate) {
          setSourceInsightsDate(prev)
        }
      }

      Button {
        showSourceDatePopover.toggle()
      } label: {
        ZStack {
          Text(dashboardDayLabel(for: sourceInsightsDate))
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .id(sourceInsightsDate)
            .transition(
              DirectionalSlideTransition(
                distance: 10,
                reduceMotion: reduceMotion,
                directionProvider: { sourceDirectionRef.direction }
              )
            )
        }
        .frame(minWidth: 52, alignment: .center)
        .frame(height: 22)
        .padding(.horizontal, 4)
        .background(
          showSourceDatePopover
            ? LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: true)
            : Color.clear,
          in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
        )
        .animation(LearningMotion.resolve(LearningMotion.focus, reduceMotion: reduceMotion), value: showSourceDatePopover)
        .clipShape(RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(String(format: "Selected date: %@", String(describing: dashboardDayLabel(for: sourceInsightsDate))))
      .popover(isPresented: $showSourceDatePopover, arrowEdge: .bottom) {
        VStack(spacing: 8) {
          DatePicker(
            "",
            selection: Binding(
              get: { sourceInsightsDate },
              set: { newDate in
                setSourceInsightsDate(newDate)
                showSourceDatePopover = false
              }
            ),
            in: ...todayStart,
            displayedComponents: .date
          )
          .datePickerStyle(.graphical)
          .labelsHidden()

          if !isToday {
            Rectangle()
              .fill(LearningTheme.hairline(for: visualStyle))
              .frame(height: 0.75)
            HStack {
              Spacer()
              Button("Back to Today") {
                setSourceInsightsDate(todayStart)
                showSourceDatePopover = false
              }
              .buttonStyle(.plain)
              .font(.caption.weight(.semibold))
              .foregroundStyle(LearningTheme.sectionAccent(for: visualStyle))
            }
          }
        }
        .padding(10)
      }

      DayChevronButton(
        systemImage: "chevron.right",
        accessibilityLabel: NSLocalizedString("Next Day", comment: ""),
        isEnabled: canGoNext
      ) {
        guard canGoNext,
              let next = calendar.date(byAdding: .day, value: 1, to: sourceInsightsDate) else { return }
        setSourceInsightsDate(next)
      }
    }
  }

  func dashboardDayLabel(for day: Date) -> String {
    if calendar.isDateInToday(day) { return NSLocalizedString("Today", comment: "") }
    if calendar.isDateInYesterday(day) { return NSLocalizedString("Yesterday", comment: "") }
    let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: .now)
    return sameYear ? Self.sameYearDayFormatter.string(from: day) : Self.otherYearDayFormatter.string(from: day)
  }

}
