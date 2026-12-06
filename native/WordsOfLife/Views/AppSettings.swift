#if os(macOS)
import SwiftUI

/// Words of Life › Settings… (⌘,): light or dark for the whole app, or as the Mac is set
/// (System Settings › Appearance), and the reading typeface. The same choices as Reader options
/// (the toolbar's Aa) and View › Appearance; ReadingLook keeps them for this device and applies
/// them to every window at once (decision 62). Labs, early features off until turned on, has its
/// own tab (LabsSettings.swift, decision 91).
struct AppSettings: View {
    var body: some View {
        TabView {
            appearance
                .tabItem { Label("Appearance", systemImage: "textformat") }
            // The copy-verses template the Services use (CopyingSettings.swift).
            CopyingSettings()
                .tabItem { Label("Copying", systemImage: "doc.on.clipboard") }
            Form { LabsSettings() }
                .formStyle(.grouped)
                .tabItem { Label("Labs", systemImage: "flask") }
        }
        .frame(width: 440)
    }

    private var appearance: some View {
        @Bindable var look = ReadingLook.shared
        return Form {
            Picker("Appearance", selection: $look.appearance) {
                ForEach(ReadingStyle.Appearance.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Text("Light or dark for the whole app: its windows, menus and the page. Match the Device follows System Settings › Appearance. The iPad keeps its own choice (Aa in its toolbar).")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Typeface", selection: $look.style.face) {
                ForEach(ReadingStyle.Face.allCases) { Text($0.name).tag($0) }
            }
        }
        .formStyle(.grouped)
    }
}
#endif
