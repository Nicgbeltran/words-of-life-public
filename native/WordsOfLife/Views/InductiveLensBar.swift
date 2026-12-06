import SwiftUI

/// Compact, dismissible bar shown above a Bible chapter while any non-destructive inductive lens is
/// active (Wave 2, Decision 210). Lets the author toggle lenses, tap a repeated Greek/Hebrew lemma chip
/// to solo-highlight just that lemma across the chapter, or turn all lenses off in one tap.
struct InductiveLensBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let overlay: ChapterLensOverlay? = model.chapter.flatMap { chapter in
            let displayed = model.pageChapter(chapter)
            return model.lensOverlay(for: displayed, isStudyBible: displayed == chapter)
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(InductiveLens.all) { kind in
                            let on = model.activeLenses.contains(kind.option)
                            Button { model.toggleLens(kind) } label: {
                                Label(kind.title, systemImage: kind.icon)
                                    .font(.caption.weight(on ? .semibold : .regular))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(on ? Theme.accent.opacity(0.15) : Color.secondary.opacity(0.08), in: Capsule())
                                    .foregroundStyle(on ? Theme.accent : .secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("lens.toggle.\(kind.rawValue)")
                        }
                    }
                }
                Button("Off") { model.clearLenses() }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lens.clear")
            }

            if let overlay, !overlay.legend.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(overlay.legend) { item in
                            let focused = item.focusKey != nil && model.focusedLensLemma == item.focusKey
                            let swatch = chipColor(item.color)
                            Button {
                                if let key = item.focusKey {
                                    model.focusLensLemma(focused ? nil : key)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(swatch)
                                        .frame(width: 7, height: 7)
                                    Text(item.title)
                                        .font(.caption2.weight(focused ? .semibold : .medium))
                                    Text("\(item.count)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(focused ? swatch.opacity(0.24) : swatch.opacity(0.10), in: Capsule())
                                .overlay(Capsule().strokeBorder(focused ? swatch : swatch.opacity(0.35), lineWidth: focused ? 1.2 : 0.6))
                            }
                            .buttonStyle(.plain)
                            .disabled(item.focusKey == nil)
                            .accessibilityIdentifier("lens.chip.\(item.id)")
                        }
                        if model.focusedLensLemma != nil {
                            Button("All words") { model.focusLensLemma(nil) }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("lens.showAll")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityIdentifier("lens.bar")
    }

    private func chipColor(_ name: String) -> Color {
        let pair = ChapterLayout.inkColors[name] ?? ChapterLayout.inkColors["gold"]!
        return Color(hex: scheme == .dark ? pair.dark : pair.light)
    }
}
