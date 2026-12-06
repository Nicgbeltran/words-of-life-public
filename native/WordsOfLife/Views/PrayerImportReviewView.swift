#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

struct PrayerImportReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var review = PrayerImportReview()
    @State private var choosing = false
    @State private var renamedPath = ""
    @State private var originalPath = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Review an Ebenezer import").font(.title2)
            Text("For future imports only. Your completed import is already in Prayer. Choose a source folder explicitly; the originals stay unchanged. Hands never count as prayer.")
            Button("Choose source folder…") { choosing = true }.disabled(review.working)
            if let source = review.source { Text(source.lastPathComponent).font(.headline) }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !review.manifest.isEmpty {
                        Text("Expected fragments: \(review.manifest["expected"] as? Int ?? 0) · Accepted receipts: \(review.manifest["accepted"] as? Int ?? 0) · Unchanged: \(review.manifest["unchanged"] as? Int ?? 0)")
                        ForEach(review.counts.keys.sorted(), id: \.self) { key in Text("\(key): \(review.counts[key] ?? 0)") }
                        Text("What each title means").font(.headline)
                        ForEach(review.names.indices, id: \.self) { i in
                            VStack(alignment: .leading) {
                                Text(review.names[i]["name"] as? String ?? "Source title")
                                Text((review.names[i]["paths"] as? [String] ?? []).joined(separator: "\n")).font(.caption)
                                Picker("About", selection: text(i, "kind", names: true)) {
                                    Text("Choose…").tag("")
                                    Text("Someone").tag("person"); Text("Myself").tag("self"); Text("A topic").tag("topic")
                                }
                                if review.names[i]["kind"] as? String == "person" {
                                    TextField("Reviewed name", text: text(i, "personName", names: true))
                                    TextField("Person UID (optional)", text: text(i, "personUID", names: true))
                                }
                            }
                        }
                        if !review.dates.isEmpty { Text("Dates needing a choice").font(.headline) }
                        ForEach(review.dates.indices, id: \.self) { i in
                            VStack(alignment: .leading) {
                                Text((review.dates[i]["sourcePath"] as? String ?? "") + " · " + (review.dates[i]["field"] as? String ?? ""))
                                Text(String(describing: review.dates[i]["raw"] ?? ""))
                                TextField("YYYY-MM-DD, weekday for a pin, or leave out", text: text(i, "choice", names: false))
                                Button("Explicitly leave this date out") { review.dates[i]["choice"] = "" }
                            }
                        }
                        DisclosureGroup("Reviewed request renames") {
                            Text("Map the current vault-relative request path to its original path. This keeps its identity and historical labels. Include .md; neither source file is changed.")
                            TextField("Current request path", text: $renamedPath)
                            TextField("Original request path", text: $originalPath)
                            Button("Keep this path mapping for checking") {
                                review.requestPathAliases[renamedPath] = originalPath
                                renamedPath = ""; originalPath = ""
                            }.disabled(renamedPath.isEmpty || originalPath.isEmpty)
                            ForEach(review.requestPathAliases.keys.sorted(), id: \.self) { path in
                                Text(path + " → " + (review.requestPathAliases[path] ?? ""))
                            }
                        }
                        Button("Check these choices") { Task { await review.refresh(saveChoices: true, model: model) } }.disabled(review.working)
                        ForEach(review.pending, id: \.self) { Text($0).foregroundStyle(.secondary) }
                        if !review.unresolved.isEmpty {
                            Text("Historical labels without a matching request (retained)").font(.headline)
                            ForEach(review.unresolved.indices, id: \.self) { i in
                                Text((review.unresolved[i]["on"] as? String ?? "") + ": " + (review.unresolved[i]["label"] as? String ?? ""))
                            }
                        }
                        ForEach(review.revisions.indices, id: \.self) { i in
                            let candidate = review.revisions[i]
                            VStack(alignment: .leading) {
                                Text("Changed source: " + (candidate["sourcePath"] as? String ?? "")).font(.headline)
                                if let payload = (candidate["ops"] as? [[String: Any]])?.first {
                                    if payload["op"] as? String == "importPrayerHand" { handReview(payload) }
                                    Text(payload["body"] as? String ?? payload["text"] as? String ?? "Changed saved hand").textSelection(.enabled)
                                    Text("Source words keep local metadata and answers unless you explicitly choose the displayed source metadata below. Earlier versions remain recoverable.").font(.caption)
                                    if payload["op"] as? String == "importPrayer", let uid = payload["uid"] as? String {
                                        Text("Current WoL words: " + (review.currentWords[uid] ?? "Unavailable")).textSelection(.enabled)
                                        DisclosureGroup("Source metadata and answer state") {
                                            ForEach(["label", "subject", "category", "priority", "prayOn", "created", "isMonument", "dailyEnabled", "status", "answeredOn", "answer"], id: \.self) { key in
                                                Text(key + ": " + String(describing: payload[key] ?? "Not supplied"))
                                            }
                                            Toggle("Also accept this source metadata and answer state", isOn: Binding(get: { review.acceptMetadata[uid] ?? false }, set: { review.acceptMetadata[uid] = $0 }))
                                        }
                                    }
                                    Button("Accept this selected source version") {
                                        Task { do { try await review.accept(candidate, model: model) } catch { review.problem = error.localizedDescription } }
                                    }.disabled(review.working || review.needsCheck)
                                } else {
                                    Text("This day contains edited or removed update occurrences. Map every earlier update to its current occurrence, or explicitly remove it, before assigning new identities.")
                                    updateDay(candidate)
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).disabled(review.working)
            }
            if review.needsCheck && !review.manifest.isEmpty { Text("Choices changed. Check them again before applying or accepting.").foregroundStyle(.secondary) }
            if review.working { ProgressView("Checking local source…") }
            if let problem = review.problem { Text(problem).foregroundStyle(.secondary).textSelection(.enabled) }
            if let result = review.result { Text(result) }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Apply reviewed new fragments") { Task { await review.apply(model) } }.disabled(!review.canApply)
            }
        }
        .padding(24).frame(minWidth: 560, idealWidth: 700, minHeight: 520, idealHeight: 720)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                let source = try result.get()
                let out = try PrayerImportReview.sessionDirectory(source: source, root: Store.folder.appending(path: "PrayerImportReviews", directoryHint: .isDirectory))
                Task { await review.choose(source, output: out, model: model) }
            } catch { review.problem = error.localizedDescription }
        }
    }

    private func handReview(_ payload: [String: Any]) -> some View {
        let uid = payload["uid"] as? String ?? ""
        let proposed = payload["entries"] as? [[String: Any]] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Current saved hand").font(.headline)
            ForEach((review.currentHands[uid] ?? []).indices, id: \.self) { i in
                let current = review.currentHands[uid]![i]
                Text(current.entries.isEmpty ? "Saved empty hand" : current.entries.joined(separator: "\n")).textSelection(.enabled)
                DisclosureGroup("Current source provenance") { Text(current.provenance).textSelection(.enabled) }
            }
            Text("Proposed saved hand · " + (payload["on"] as? String ?? "")).font(.headline)
            Text(proposed.isEmpty ? "Saved empty hand" : proposed.map {
                ($0["label"] as? String ?? "Prayer") + " · " + ($0["prayerUID"] as? String ?? "Unresolved")
            }.joined(separator: "\n")).textSelection(.enabled)
            DisclosureGroup("Proposed source provenance") {
                Text((try? ClaudeOps.prayerJSON(["rawEntries": payload["rawEntries"] ?? [], "blocks": payload["blocks"] ?? []])) ?? "Unavailable").textSelection(.enabled)
            }
        }
    }

    private func updateDay(_ candidate: [String: Any]) -> some View {
        let previous = candidate["previousItems"] as? [[String: Any]] ?? []
        let current = candidate["updates"] as? [[String: Any]] ?? []
        let hash = candidate["reviewHash"] as? String ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(previous.indices, id: \.self) { i in
                let uid = previous[i]["recordUID"] as? String ?? ""
                let old = review.currentUpdates[previous[i]["versionUID"] as? String ?? uid]
                Text("Earlier update: " + (old ?? uid)).textSelection(.enabled)
                Picker("Current source occurrence", selection: Binding(get: { review.updateChoices[hash]?[uid] ?? 0 }, set: {
                    review.updateChoices[hash, default: [:]][uid] = $0
                })) {
                    Text("Choose…").tag(0)
                    Text("Explicitly remove this earlier update").tag(-1)
                    ForEach(current.indices, id: \.self) { index in
                        Text("\(index + 1): " + (current[index]["text"] as? String ?? "")).tag(index + 1)
                    }
                }
            }
            Text("Unassigned current occurrences will become new updates after every earlier identity is accounted for.").font(.caption)
            Button("Check this occurrence mapping") {
                Task { do { try await review.reconcile(candidate, model: model) } catch { review.problem = error.localizedDescription } }
            }.disabled(review.working)
        }
    }

    private func text(_ index: Int, _ key: String, names: Bool) -> Binding<String> {
        Binding(get: { (names ? review.names[index] : review.dates[index])[key] as? String ?? "" }, set: { value in
            if names { review.names[index][key] = value.isEmpty && key != "kind" ? NSNull() : value as Any }
            else { review.dates[index][key] = value }
        })
    }
}
#endif
