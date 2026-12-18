import Charts
import Defaults
import SwiftUI

struct UnifiedStudyTimeControlView: View {
  static let sessionTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.dateFormat = "M/d HH:mm"
    return formatter
  }()

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var studyTracker = StudyTimeTracker.shared
  @Default(.autoTrackInAppStudyTime) var autoTrackInAppStudyTime

  @State var showTimePanelPopover: Bool = false
  @State var manualLogMinutes: Int = 20
  @State var manualLogDate: Date = .now

  var elevatedCardBackground: Color {
    LearningTheme.glassCardFill(for: visualStyle)
  }

  var body: some View {
    Group {
      if studyTracker.isRunning {
        HStack(spacing: 7) {
          Circle()
            .fill(studyTracker.isFocusPaused ? LearningTheme.amber : LearningTheme.pomodoroGreen)
            .frame(width: 7, height: 7)

          FocusTimerElapsedText()

          Button {
            if studyTracker.isFocusPaused {
              studyTracker.resumeFocusTimer()
            } else {
              studyTracker.pauseFocusTimer()
            }
          } label: {
            Image(systemName: studyTracker.isFocusPaused ? "play.fill" : "pause.fill")
              .font(LearningFont.pt9p5Semibold)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
              .frame(width: 20, height: 20)
              .background(LearningTheme.controlSurfaceFill(for: visualStyle), in: Circle())
          }
          .buttonStyle(MarginPressButtonStyle(scale: 0.92))

          Button {
            _ = studyTracker.stopAndSaveFocusTimer()
          } label: {
            Text("Save")
              .font(.caption.weight(.medium))
              .foregroundStyle(LearningTheme.primaryCTAForeground(for: visualStyle))
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(LearningTheme.primaryCTAFill(for: visualStyle), in: Capsule())
          }
          .buttonStyle(MarginPressButtonStyle(scale: 0.95))

          Button {
            studyTracker.discardFocusTimer()
          } label: {
            Image(systemName: "xmark")
              .font(LearningFont.pt9p5Semibold)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          }
          .buttonStyle(MarginPressButtonStyle(scale: 0.92))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(
          LearningTheme.accentBadgeFill(for: visualStyle),
          in: Capsule()
        )
        .overlay(
          Capsule()
            .strokeBorder(
              LearningTheme.accentBadgeBorder(for: visualStyle),
              lineWidth: LearningTheme.thinBorderWidth
            )
        )
      } else {
        let isActiveNow = studyTracker.isAutoTrackingActive
        let dotColor: Color = {
          if isActiveNow { return LearningTheme.pomodoroGreen }
          if studyTracker.isAutoPausedForIdle { return LearningTheme.amber }
          return .secondary.opacity(0.45)
        }()

        Button {
          manualLogDate = .now
          showTimePanelPopover.toggle()
        } label: {
          HStack(spacing: 6) {
            Circle()
              .fill(dotColor)
              .frame(width: 7, height: 7)

            Text("Timer & Tracking")
              .font(.caption.weight(.semibold))
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

            Image(systemName: "chevron.down")
              .font(LearningFont.pt8p5Semibold)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          }
          .padding(.horizontal, 11)
          .padding(.vertical, 5.5)
          .background(
            isActiveNow
              ? LearningTheme.accentBadgeFill(for: visualStyle)
              : LearningTheme.surfaceFill(for: visualStyle),
            in: Capsule()
          )
          .overlay(
            Capsule()
              .strokeBorder(
                isActiveNow
                  ? LearningTheme.accentBadgeBorder(for: visualStyle)
                  : LearningTheme.hairline(for: visualStyle),
                lineWidth: LearningTheme.thinBorderWidth
              )
          )
        }
        .buttonStyle(MarginPressButtonStyle(scale: 0.97))
        .popover(isPresented: $showTimePanelPopover, arrowEdge: .bottom) {
          unifiedTimePanelPopover
        }
      }
    }
    .fixedSize()
  }

  var unifiedTimePanelPopover: some View {
    let recent = studyTracker.recentSessions(limit: 12)

    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Button {
          showTimePanelPopover = false
          studyTracker.startFocusTimer()
        } label: {
          HStack(spacing: 5) {
            Image(systemName: "play.fill")
              .font(LearningFont.pt10)
            Text("Start Focus Timer")
              .font(.caption.weight(.semibold))
          }
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: LearningTheme.itemCornerRadius))

        Spacer()

        Toggle("Auto-Track", isOn: $autoTrackInAppStudyTime)
          .toggleStyle(.switch)
          .controlSize(.mini)
          .font(.caption)
          .tint(LearningTheme.primaryAccent(for: visualStyle))
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: 0.75)

      VStack(alignment: .leading, spacing: 8) {
        Text("Log Time Manually")
          .font(.caption.weight(.semibold))
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

        HStack(spacing: 6) {
          ForEach([10, 15, 30, 60], id: \.self) { mins in
            let isSelected = manualLogMinutes == mins
            Button {
              withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
                manualLogMinutes = mins
              }
            } label: {
              Text(String(format: NSLocalizedString("%@ min", comment: ""), String(describing: mins)))
                .font(.caption.weight(isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(isSelected ? LearningTheme.sectionAccent(for: visualStyle) : .primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                  isSelected
                    ? LearningTheme.accentBadgeFill(for: visualStyle)
                    : LearningTheme.controlSurfaceFill(for: visualStyle),
                  in: Capsule()
                )
                .overlay(
                  Capsule()
                    .strokeBorder(
                      isSelected
                        ? LearningTheme.accentBadgeBorder(for: visualStyle)
                        : LearningTheme.hairline(for: visualStyle),
                      lineWidth: LearningTheme.thinBorderWidth
                    )
                )
            }
            .buttonStyle(MarginPressButtonStyle(scale: 0.95))
          }

          Spacer()

          Stepper("", value: $manualLogMinutes, in: 1...300, step: 5)
            .labelsHidden()
            .controlSize(.small)
        }

        HStack(spacing: 8) {
          DatePicker(
            "",
            selection: $manualLogDate,
            in: ...Date.now,
            displayedComponents: .date
          )
          .labelsHidden()
          .controlSize(.small)

          Spacer()

          Button(String(format: NSLocalizedString("Add %@ minutes", comment: ""), String(describing: manualLogMinutes))) {
            studyTracker.logManualSession(minutes: manualLogMinutes, on: manualLogDate)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.primaryAccent(for: visualStyle)))
        }
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: 0.75)

      VStack(alignment: .leading, spacing: 6) {
        Text("Recent Activity")
          .font(.caption.weight(.semibold))
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

        if recent.isEmpty {
          Text("No time records yet")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 10)
        } else {
          ScrollView {
            VStack(spacing: 5) {
              ForEach(recent) { session in
                HStack(spacing: 8) {
                  Text(Self.sessionTimeFormatter.string(from: session.startedAt ?? session.date))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                    .frame(width: 72, alignment: .leading)

                  Text(StudySessionKind.parse(session.kind).displayName)
                    .font(.caption2)
                    .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
                    .lineLimit(1)

                  Spacer(minLength: 4)

                  Text(StatisticsDashboardView.formatDurationText(seconds: session.durationSeconds))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

                  Button {
                    withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
                      studyTracker.deleteSession(id: session.id)
                    }
                  } label: {
                    Image(systemName: "trash")
                      .font(LearningFont.pt10)
                      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                  }
                  .buttonStyle(MarginPressButtonStyle(scale: 0.9))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                  LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.04),
                  in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                )
              }
            }
          }
          .frame(maxHeight: 150)
          .scrollIndicators(.hidden)
        }
      }
    }
    .padding(14)
    .frame(width: 300)
  }
}


/// 专注计时数字隔离视图：只有该子视图观察 1Hz 的 elapsedSeconds，
/// 暂停 / 保存 / 放弃按钮与统计看板其余部分不随每秒计时重算。
private struct FocusTimerElapsedText: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @State private var studyTracker = StudyTimeTracker.shared

  var body: some View {
    Text(studyTracker.formattedElapsed)
      .font(.subheadline.weight(.semibold).monospacedDigit())
      .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
  }
}
