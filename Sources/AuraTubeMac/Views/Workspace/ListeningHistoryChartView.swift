import Charts
import SwiftUI
import AuraTubeCore

private struct DailyListeningPoint: Identifiable {
    let id: String
    let dayLabel: String
    let minutes: Double
    let totalSeconds: Int
    let isToday: Bool
}

/// Native Swift Charts 7-day bar chart showing daily listening minutes/hours.
struct ListeningHistoryChartView: View {
    let dailyListeningSeconds: [String: Int]
    let history: [HistoryItem]

    private static let shortWeekdays = ["Dom", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb"]

    private var chartSummary: (points: [DailyListeningPoint], totalSec: Int, avgSec: Int) {
        let calendar = Calendar.current
        let now = Date()
        let todayKey = TimeFormatting.localDateKey(for: now, calendar: calendar)

        var historySecByDate: [String: Int] = [:]
        for item in history {
            let playedDate = Date(timeIntervalSince1970: Double(item.playedAt) / 1000.0)
            let key = TimeFormatting.localDateKey(for: playedDate, calendar: calendar)
            let listenedSec = max(item.lastPosition, 180)
            historySecByDate[key, default: 0] += listenedSec
        }

        var points: [DailyListeningPoint] = []
        var sumSec = 0

        for offset in (0...6).reversed() {
            let date = calendar.date(byAdding: .day, value: -offset, to: now) ?? now
            let key = TimeFormatting.localDateKey(for: date, calendar: calendar)
            let stored = dailyListeningSeconds[key] ?? 0
            let effective = max(stored, historySecByDate[key] ?? 0)
            sumSec += effective

            let weekdayIdx = (calendar.component(.weekday, from: date) - 1) % 7
            let label = (key == todayKey) ? "Hoy" : Self.shortWeekdays[weekdayIdx]

            points.append(
                DailyListeningPoint(
                    id: key,
                    dayLabel: label,
                    minutes: Double(effective) / 60.0,
                    totalSeconds: effective,
                    isToday: key == todayKey
                )
            )
        }

        return (points, sumSec, sumSec / 7)
    }

    var body: some View {
        let summary = chartSummary

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Últimos 7 días")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 6) {
                    Text("Total **\(formatSummary(summary.totalSec))**")
                    Text("·").foregroundStyle(.tertiary)
                    Text("Media **\(formatSummary(summary.avgSec))/día**")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Chart(summary.points) { point in
                BarMark(
                    x: .value("Día", point.dayLabel),
                    y: .value("Minutos", max(point.minutes, 1.5))
                )
                .foregroundStyle(point.isToday ? Color.accentColor : Color.secondary.opacity(0.45))
                .cornerRadius(5)
                .annotation(position: .top, spacing: 3) {
                    Text(shortValueLabel(point.totalSeconds))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(point.isToday ? Color.primary : Color.secondary)
                }
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel()
                        .font(.caption2.monospaced())
                }
            }
            .frame(height: 112)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func formatSummary(_ totalSec: Int) -> String {
        let totalMins = Int((Double(totalSec) / 60.0).rounded())
        if totalMins < 60 {
            return "\(totalMins) min"
        }
        return String(format: "%.1f h", Double(totalSec) / 3600.0)
    }

    private func shortValueLabel(_ totalSec: Int) -> String {
        if totalSec >= 3600 {
            return String(format: "%.1fh", Double(totalSec) / 3600.0)
        }
        return "\(Int((Double(totalSec) / 60.0).rounded()))m"
    }
}
