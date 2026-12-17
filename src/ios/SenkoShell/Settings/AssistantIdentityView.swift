import SwiftUI
import PhotosUI

struct SoulSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cloudSync.v2.enabled") private var syncEnabled = false
    @State private var editor = SoulIdentityDraft(file: SoulMDParser.parse(SoulStore.defaultContent))
    @State private var loaded = false
    @State private var syncing = false
    @State private var discard = false
    @State private var reset = false
    @State private var emojiPicker = false
    @State private var photoPicker = false
    @State private var photo: PhotosPickerItem?
    @State private var error: String?
    @State private var feedback: String?
    @State private var feedbackTask: Task<Void,Never>?
    private var overBudget: Bool { SoulStore.isOverLimit(editor.draft.body).isOverLimit }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Menu {
                        Button("Emoji") { emojiPicker = true }
                        Button("Choose photo") { photoPicker = true }
                        if !editor.draft.metadata.icon.isEmpty {
                            Button("Use default") { editor.draft.metadata.icon = "" }
                        }
                    } label: {
                        Group {
                            if editor.draft.metadata.icon.isEmpty { Image("SenkoMark").resizable().scaledToFit() }
                            else { SoulIconView(icon: editor.draft.metadata.icon,size: 56) }
                        }.frame(width: 64,height: 64)
                    }.accessibilityLabel("Edit icon")
                    VStack(alignment: .leading,spacing: 6) {
                        Text(editor.saveValue.metadata.name.isEmpty ? "Senko" : editor.saveValue.metadata.name).senkoType(.title)
                        Text(editor.draft.metadata.style.isEmpty ? AppLocalized("Your assistant, your way.") : editor.draft.metadata.style)
                            .foregroundStyle(SenkoColor.secondary)
                    }
                }.padding(.vertical,8)
                TextField("Name",text: $editor.draft.metadata.name).accessibilityIdentifier("identity.name").frame(minHeight: 48)
            }
            Section("Tone") {
                HStack {
                    ForEach(["Concise","Friendly","Detailed"],id: \.self) { tone in
                        Button { editor.draft.metadata.style = Bundle.main.localizedString(forKey: tone,value: tone,table: nil) } label: { Text(Bundle.main.localizedString(forKey: tone,value: tone,table: nil)).frame(maxWidth: .infinity,minHeight: 48) }.buttonStyle(.borderless)
                    }
                }
                TextField("Tone",text: $editor.draft.metadata.style,axis: .vertical)
                    .accessibilityIdentifier("identity.tone").frame(minHeight: 48)
                Picker("Language",selection: $editor.draft.metadata.lang) {
                    Text("Auto").tag("auto")
                    Text("Chinese").tag("zh")
                    Text("English").tag("en")
                    if !["auto","zh","en"].contains(editor.draft.metadata.lang) {
                        Text(editor.draft.metadata.lang).tag(editor.draft.metadata.lang)
                    }
                }.frame(minHeight: 48)
            }
            Section {
                TextEditor(text: $editor.draft.body).frame(minHeight: 240)
                    .accessibilityIdentifier("identity.instructions")
                    .overlay(alignment: .topLeading) {
                        if editor.draft.body.isEmpty {
                            Text("Describe how you want Senko to respond.").foregroundStyle(.tertiary)
                                .padding(.top,8).padding(.leading,5).allowsHitTesting(false)
                        }
                    }
            } header: { Text("Instructions") } footer: {
                HStack {
                    Text("\(SoulStore.tokenCount(editor.draft.body)) / \(SoulStore.bodyTokenLimit)").monospacedDigit()
                    if overBudget { Text("Too long").foregroundStyle(SenkoColor.error) }
                }.accessibilityElement(children: .combine)
            }
            Section {
                Button("Save",action: save).disabled(!editor.isDirty || overBudget || syncing).frame(minHeight: 48)
                Button("Reset to default",role: .destructive) { reset = true }.frame(minHeight: 48)
                if syncEnabled {
                    Button { sync() } label: {
                        HStack { Text("Sync now");Spacer();if syncing { SenkoSpinner() } }
                    }.disabled(editor.isDirty || syncing).frame(minHeight: 48)
                }
            } footer: { Text("Changes stay here until you save.") }
        }
        .disabled(syncing)
        .senkoSettingsPage().senkoNavigationTitle(Text("Assistant identity"))
        .navigationBarBackButtonHidden(true)
        .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Back") { if editor.isDirty { discard = true } else { dismiss() } } } }
        .interactiveDismissDisabled(editor.isDirty)
        .overlay(alignment: .top) {
            if let feedback { Text(feedback).padding(.horizontal,16).padding(.vertical,8).background(.regularMaterial,in: Capsule()) }
        }
        .onAppear { if !loaded { editor.load(SoulStore.load() ?? SoulMDParser.parse(SoulStore.defaultContent));loaded = true } }
        .confirmationDialog("Discard changes?",isPresented: $discard,titleVisibility: .visible) {
            Button("Discard",role: .destructive) { dismiss() };Button("Cancel",role: .cancel) {}
        }
        .confirmationDialog("Reset to default?",isPresented: $reset,titleVisibility: .visible) {
            Button("Reset",role: .destructive) { editor.draft = SoulMDParser.parse(SoulStore.defaultContent) }
        }
        .sheet(isPresented: $emojiPicker) { IdentityEmojiSheet(icon: $editor.draft.metadata.icon) }
        .photosPicker(isPresented: $photoPicker,selection: $photo,matching: .images)
        .onChange(of: photo) { item in
            guard let item else { return }
            Task {
                defer { if photo == item { photo = nil } }
                do {
                    let bytes = try await item.loadTransferable(type: Data.self)
                    guard photo == item else { return }
                    guard let bytes,let image = UIImage(data: bytes) else {
                        error = AppLocalized("Could not open this image.");return
                    }
                    switch SoulIconImage.encode(image) {
                    case .success(let icon): editor.draft.metadata.icon = icon
                    case .failure(let failure): error = failure.localizedDescription
                    }
                } catch { if photo == item { self.error = error.localizedDescription } }
            }
        }
        .alert("Error",isPresented: Binding(get: { error != nil },set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
    private func save() {
        do { try editor.save(using: SoulStore.save);showFeedback("Saved",seconds: 1.5) }
        catch { self.error = error.localizedDescription }
    }
    private func sync() {
        guard !editor.isDirty,!syncing else { return }
        syncing = true
        Task {
            await ChatStore.shared.markDirty(recordType: "SoulV2",recordId: "soul")
            _ = await ForceSyncHelper.bidirectionalSync(recordTypes: ["SoulV2"])
            editor.load(SoulStore.load() ?? SoulMDParser.parse(SoulStore.defaultContent))
            syncing = false;showFeedback("Queued",seconds: 2)
        }
    }
    private func showFeedback(_ text: String,seconds: Double) {
        feedbackTask?.cancel();feedback = Bundle.main.localizedString(forKey: text,value: text,table: nil)
        feedbackTask = Task {
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000));feedback = nil }
            catch {}
        }
    }
}

private struct IdentityEmojiSheet: View {
    @Binding var icon: String
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    private let suggestions = ["✨","🌻","🦉","🐱","🦊","🐳","🌙","☀️","🌿","🎨","📚","🧭","💡","🚀","🎵","🤖"]
    var body: some View {
        NavigationStack {
            Form {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()),count: 4)) {
                    ForEach(suggestions,id: \.self) { emoji in Button(emoji) { input = emoji }.buttonStyle(.borderless).senkoType(.display).frame(minHeight: 48) }
                }
                TextField("Emoji",text: $input).senkoType(.display).accessibilityIdentifier("identity.emoji.input")
                    .onChange(of: input) { input = normalizeIdentityEmoji($0) }
                Button("Set") { icon = input;dismiss() }.disabled(input.isEmpty)
                    .frame(minHeight: 48).accessibilityIdentifier("identity.emoji.set")
            }.senkoNavigationTitle(Text("Edit icon"))
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }.presentationDetents([.medium,.large])
    }
}
