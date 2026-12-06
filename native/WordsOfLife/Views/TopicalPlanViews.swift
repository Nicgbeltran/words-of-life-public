import SwiftUI

/// Dynamic Topical Reading Plans builder (Wave 5, Decision 213).
/// Generates day-by-day reading plans from any Subject (`subjects.sqlite3`) or curated Book Group
/// and saves them directly into the CloudKit-synced `ReadingPlan` model (`kind: "topical"`).
struct TopicalPlanPage: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void

    @State private var mode = 0 // 0 = Curated Book Groups, 1 = Library Subjects
    @State private var selectedPresetID: String = TopicalReadingPlan.presets.first?.id ?? "gospels"
    @State private var subjectQuery = ""
    @State private var matchedSubjects: [Subjects.Subject] = []
    @State private var selectedSubject: Subjects.Subject? = nil
    @State private var days = 21
    @State private var previewSchedule: [[String]] = []
    @State private var statusMessage: String? = nil

    private var selectedPreset: TopicalReadingPlan.Preset {
        TopicalReadingPlan.presets.first { $0.id == selectedPresetID } ?? TopicalReadingPlan.presets[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Topical Reading Plans",
                subtitle: "Generate a custom multi-day reading schedule from any biblical theme, Subject, or book group — synced across Mac, iPad, and iPhone."
            )

            Picker("Source", selection: $mode) {
                Text("Book Groups").tag(0)
                Text("By Subject").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("topicalPlan.source")

            if mode == 0 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                    ForEach(TopicalReadingPlan.presets) { preset in
                        let chosen = preset.id == selectedPresetID
                        Button {
                            selectedPresetID = preset.id
                            days = preset.defaultDays
                            rebuildPreview()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(preset.title).font(.callout.weight(.semibold))
                                Text(preset.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(chosen ? Theme.accent.opacity(0.14) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? Theme.accent : Theme.rule, lineWidth: chosen ? 1.4 : 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Search subjects (e.g. Grace, Prayer, Covenant, Holy Spirit…)", text: $subjectQuery)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: subjectQuery) { _, q in searchSubjects(q) }
                        .accessibilityIdentifier("topicalPlan.subjectSearch")

                    if !matchedSubjects.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(matchedSubjects) { sub in
                                    let chosen = selectedSubject?.id == sub.id
                                    Button {
                                        selectedSubject = sub
                                        rebuildPreview()
                                    } label: {
                                        Text(sub.name)
                                            .font(.caption.weight(chosen ? .semibold : .regular))
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(chosen ? Theme.accent.opacity(0.16) : Color.secondary.opacity(0.08), in: Capsule())
                                            .foregroundStyle(chosen ? Theme.accent : .primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    } else if !subjectQuery.isEmpty {
                        Text("No subjects matching “\(subjectQuery)”.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 12) {
                Text("Plan length").font(.callout.weight(.medium))
                Picker("Days", selection: $days) {
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                    Text("21 days").tag(21)
                    Text("30 days").tag(30)
                    Text("60 days").tag(60)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: days) { _, _ in rebuildPreview() }
            }

            if !previewSchedule.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PREVIEW (\(previewSchedule.count) DAYS)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(previewSchedule.prefix(6).enumerated()), id: \.offset) { idx, readings in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Day \(idx + 1)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 50, alignment: .trailing)
                            Text(readings.joined(separator: ", "))
                                .font(.callout)
                                .lineLimit(1)
                        }
                    }
                    if previewSchedule.count > 6 {
                        Text("… plus \(previewSchedule.count - 6) more days").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack(spacing: 12) {
                Button {
                    startPlan()
                } label: {
                    Label("Start Topical Plan", systemImage: "calendar.badge.plus")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(previewSchedule.isEmpty)
                .accessibilityIdentifier("topicalPlan.start")

                if let statusMessage {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            if matchedSubjects.isEmpty {
                matchedSubjects = model.subjects.areas().flatMap(\.subjects).prefix(12).map { $0 }
                if selectedSubject == nil { selectedSubject = matchedSubjects.first }
            }
            rebuildPreview()
        }
        .onChange(of: mode) { _, _ in rebuildPreview() }
    }

    private func searchSubjects(_ q: String) {
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            matchedSubjects = Array(model.subjects.areas().flatMap(\.subjects).prefix(12))
        } else {
            matchedSubjects = model.subjects.named(trimmed, most: 12)
        }
        if let first = matchedSubjects.first {
            selectedSubject = first
            rebuildPreview()
        }
    }

    private func rebuildPreview() {
        let books = model.books
        if mode == 0 {
            previewSchedule = TopicalReadingPlan.scheduleForBooks(selectedPreset.books, libraryBooks: books, days: days)
        } else if let sub = selectedSubject {
            previewSchedule = TopicalReadingPlan.scheduleForSubject(subjectID: sub.id, subjects: model.subjects, libraryBooks: books, days: days)
        } else {
            previewSchedule = []
        }
    }

    private func startPlan() {
        guard !previewSchedule.isEmpty else { return }
        let title = mode == 0
            ? "\(selectedPreset.title) (\(previewSchedule.count) days)"
            : "\(selectedSubject?.name ?? "Topical") Plan (\(previewSchedule.count) days)"
        do {
            _ = try model.actions.startPlan(
                kind: "topical",
                books: model.books,
                calendar: previewSchedule,
                named: title,
                today: model.today
            )
            model.changed()
            statusMessage = "Started “\(title)” — now live in Today."
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
