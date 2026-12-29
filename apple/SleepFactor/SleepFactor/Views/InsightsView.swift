import Charts
import SleepFactorKit
import SwiftUI

struct InsightsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let goalMetrics = Set(model.goal.metrics)
        let shown = model.reports.flatMap(\.worthShowing).sorted(by: Insight.isStronger)
        let forGoal = shown.filter { goalMetrics.contains($0.metric) }
        let others = shown.filter { !goalMetrics.contains($0.metric) }
        let building = model.reports.filter { !$0.isReady }.sorted { $0.progress > $1.progress }
        let noPattern = model.reports.filter { $0.isReady && $0.worthShowing.isEmpty }
        NavigationStack {
            List {
                Section {
                    Picker("Your goal", selection: $model.goal) { ForEach(SleepGoal.allCases) { Text($0.label).tag($0) } }
                }
                if forGoal.isEmpty {
                    Section {
                        Text("No clear pattern for this goal yet. Keep logging, and check back in a few days.").foregroundStyle(.secondary)
                    }
                } else {
                    cards("For your goal", forGoal)
                }
                if !others.isEmpty { cards("Also worth knowing", others) }
                if !building.isEmpty {
                    Section {
                        ForEach(building) { ProgressRow(report: $0) }
                    } header: {
                        Text("Still learning")
                    } footer: {
                        Text("Each habit needs \(InsightEngine.minimumNights) nights. Yes or no habits need \(InsightEngine.minimumNights) of each.")
                    }
                }
                if !noPattern.isEmpty {
                    Section("No clear link so far") {
                        ForEach(noPattern) { report in
                            LabeledContent { Text("\(report.pairedNights) nights") } label: { Label(report.habit.name, systemImage: report.habit.symbol) }
                        }
                    }
                }
            }
            .navigationTitle("Insights")
            .modifier(ProfileButton())
            .navigationDestination(for: Insight.self) { InsightView(insight: $0) }
        }
    }

    private func cards(_ title: String, _ insights: [Insight]) -> some View {
        Section(title) {
            ForEach(insights) { insight in
                NavigationLink(value: insight) { InsightSummary(insight: insight) }
            }
        }
    }
}

private struct ProgressRow: View {
    let report: HabitReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(report.habit.name, systemImage: report.habit.symbol)
            ProgressView(value: report.progress)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let need = InsightEngine.minimumNights
        return report.habit.kind == .yesNo
            ? "\(min(report.yesNights, need)) of \(need) nights with it, \(min(report.noNights, need)) of \(need) without"
            : "\(report.pairedNights) of \(need) nights"
    }
}

struct InsightSummary: View {
    let insight: Insight

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: insight.effect.symbol).font(.title3).foregroundStyle(insight.effect.color).frame(width: 28)
                .accessibilityLabel(insight.effect.label)
            VStack(alignment: .leading, spacing: 3) {
                Text(insight.headline).font(.headline)
                Text(insight.condition).foregroundStyle(.secondary)
                Text(insight.evidence).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct InsightCard: View {
    let insight: Insight

    var body: some View {
        Card { InsightSummary(insight: insight) }
    }
}

struct InsightView: View {
    let insight: Insight
    @Environment(AppModel.self) private var model

    var body: some View {
        // The same insight from the latest results, in case something was logged while this page is open.
        let current = model.reports.lazy.flatMap(\.insights).first { $0.id == insight.id } ?? insight
        let others = model.reports.first { $0.habit.id == insight.habit.id }?.worthShowing.filter { $0.id != insight.id } ?? []
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(current.effect.label, systemImage: current.effect.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(current.effect.color)
                    Text(current.headline).font(.system(.title, design: .rounded, weight: .bold))
                    Text(current.condition).font(.title3).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(axisTitle(current.metric)).font(.subheadline).foregroundStyle(.secondary)
                    switch current.pattern {
                    case .groups(let yes, let no, _, _): groupChart(current, yes: yes, no: no)
                    case .trend: trendChart(current)
                    }
                }
                .padding(.vertical, 8)
            } footer: {
                Text(chartNote(current))
            }
            Section("How sure is this?") {
                Text("\(current.evidence).")
                Text("This shows what went together, not what caused what. Something else, such as weekends, could explain both.")
                    .foregroundStyle(.secondary)
            }
            if !others.isEmpty {
                Section("Also with \(insight.habit.name)") {
                    ForEach(others) { other in NavigationLink(value: other) { InsightSummary(insight: other) } }
                }
            }
        }
        .navigationTitle(insight.habit.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func axisTitle(_ metric: SleepMetric) -> String {
        switch metric.unit {
        case .minutes: metric.label
        case .count: "\(metric.label) a night"
        case .score: "\(metric.label), 1 to 10"
        }
    }

    private func chartNote(_ insight: Insight) -> String {
        if case .groups = insight.pattern { return "Each dot is one night. The line is the middle night of each group." }
        return "Each dot is one night. The line shows the overall trend."
    }

    /// Every night as a dot, spread sideways so that equal nights stay visible.
    private func groupChart(_ insight: Insight, yes: Statistics.Box?, no: Statistics.Box?) -> some View {
        Chart {
            ForEach(insight.points.filter { !$0.isExcluded }, id: \.night) { point in
                PointMark(x: .value("Group", point.habitValue + spread(point.night)), y: .value(insight.metric.label, point.sleepValue))
                    .foregroundStyle(Color.brand.opacity(0.45)).symbolSize(50)
            }
            ForEach([(0.0, no), (1.0, yes)], id: \.0) { x, box in
                if let box {
                    RuleMark(xStart: .value("From", x - 0.32), xEnd: .value("To", x + 0.32), y: .value("Middle", box.median))
                        .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .annotation(position: .top, alignment: .center) {
                            Text(value(box.median, insight.metric)).font(.caption.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Color.card, in: .capsule)
                        }
                }
            }
        }
        .chartXScale(domain: -0.5...1.5)
        .chartXAxis { AxisMarks(values: [0.0, 1.0]) { mark in AxisValueLabel(anchor: .top) { Text(mark.as(Double.self) == 1 ? "With it" : "Without").font(.subheadline) } } }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis { sleepAxis(insight) }
        .frame(height: 260)
        .accessibilityLabel("Nights with and without \(insight.habit.name)")
    }

    /// Whole hours or fractions of an hour for lengths of time, and the usual steps for everything else.
    @AxisContentBuilder private func sleepAxis(_ insight: Insight) -> some AxisContent {
        if insight.metric.unit == .minutes {
            let values = insight.points.filter { !$0.isExcluded }.map(\.sleepValue)
            let low = values.min() ?? 0, high = values.max() ?? 60
            let step: Double = high - low > 180 ? 60 : high - low > 60 ? 30 : 15
            AxisMarks(values: Array(stride(from: (low / step).rounded(.down) * step, through: (high / step).rounded(.up) * step, by: step))) { mark in
                AxisGridLine()
                AxisValueLabel { if let minutes = mark.as(Double.self) { Text(Insight.minutes(minutes)) } }
            }
        } else {
            AxisMarks()
        }
    }

    private func trendChart(_ insight: Insight) -> some View {
        let points = insight.points.filter { !$0.isExcluded }
        let line = Statistics.regression(points.map(\.habitValue), points.map(\.sleepValue))
        let low = points.map(\.habitValue).min() ?? 0, high = points.map(\.habitValue).max() ?? 1
        return Chart {
            ForEach(points, id: \.night) { point in
                PointMark(x: .value("Habit", point.habitValue), y: .value(insight.metric.label, point.sleepValue))
                    .foregroundStyle(Color.brand.opacity(0.45)).symbolSize(50)
            }
            if let line {
                ForEach([low, high], id: \.self) { x in
                    LineMark(x: .value("Habit", x), y: .value("Trend", line.intercept + line.slope * x))
                        .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
        }
        .chartXAxisLabel(xLabel(insight.habit), alignment: .center)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis { sleepAxis(insight) }
        .frame(height: 260)
        .accessibilityLabel("\(insight.metric.label) against \(xLabel(insight.habit))")
    }

    private func xLabel(_ habit: Habit) -> String {
        switch habit.kind {
        case .time: "Minutes before falling asleep"
        case .drinks: "\(habit.name) in your body at bedtime, \(habit.levelUnit)"
        default: habit.unit ?? habit.name
        }
    }

    private func value(_ number: Double, _ metric: SleepMetric) -> String {
        metric.unit == .minutes ? Insight.minutes(number) : number.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func spread(_ day: Day) -> Double { Double((day.ordinal &* 7919) % 100) / 100 * 0.5 - 0.25 }
}
