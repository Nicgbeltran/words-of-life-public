import SwiftUI

/// A note's verses row with **As printed** at its end, and the reprinted verse under it when
/// opened (lane printed-verse). The older works print the verse before each note; the note is
/// shown from the writer's first words, and this opens the verse as the work prints it (Calvin's
/// Latin, a writer's own translation, Geneva's keys). Shown only on a note that has one; closed at
/// first, kept while the note is on screen, never saved. A long note's Read more is under its
/// words and counts none of this.
struct AsPrintedRow<Label: View>: View {
    /// The verse as the work prints it; nil when the note has none (the row is then the label alone).
    let printed: String?
    /// The work's short name, for the button's hint.
    var work = ""
    /// False where the label ends with its own spacer and buttons (As printed then stands beside them).
    var spaced = true
    @ViewBuilder var label: Label
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                label
                if printed != nil {
                    if spaced { Spacer(minLength: 6) }
                    Button {
                        open.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Text("As printed")
                            Image(systemName: "chevron.down").imageScale(.small).rotationEffect(.degrees(open ? 180 : 0))
                        }
                        .font(.caption)
                        .foregroundStyle(open ? Theme.ink : Theme.muted)
                        // Room for a finger: the words are caption-high.
                        .padding(.leading, 8).padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help(work.isEmpty ? "The verse as this work prints it before its note" : "The verse as \(work) prints it before its note")
                    .accessibilityLabel("As printed")
                    .accessibilityValue(open ? "shown" : "hidden")
                    .accessibilityHint("The verse as the work prints it before its note")
                    .accessibilityIdentifier("asPrinted")
                }
            }
            if open, let printed {
                Text(printed)
                    .font(.study(13.5)).lineSpacing(3).foregroundStyle(Theme.muted).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Theme.muted.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("asPrinted.verse")
            }
        }
        // A row is reused for the next chapter's note or the next work's (entries are kept by
        // their place in the list): the verse opened on one note is never left open on another.
        .onChange(of: printed) { _, _ in open = false }
    }
}
