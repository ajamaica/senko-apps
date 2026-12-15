import SwiftUI

/// The Ask Senko panel's transcript: the chat's own message list (`CollectionViewMessageListV3`) on the document's chat
/// VM, with the panel's transcript actions (`ChatTranscriptActions.embedded`). The same VM can show in the chat screen
/// at the same time (iPad: chat beside an editor); both lists follow it.
struct EditorChatTranscript: View {
    @ObservedObject var vm: AIChatViewModel
    /// The composer's height under the list: the list's bottom inset.
    let composerHeight: CGFloat
    /// A message was put back in the composer for editing (its text).
    let onEdit: (String) -> Void

    @State private var didLoad = false

    init(vm: AIChatViewModel, composerHeight: CGFloat, onEdit: @escaping (String) -> Void) {
        self.vm = vm
        self.composerHeight = composerHeight
        self.onEdit = onEdit
    }

    var body: some View {
        CollectionViewMessageListV3(
            vm: vm,
            inputFocused: false,
            actions: .embedded(vm: vm, onEdit: onEdit),
            maxContentWidth: 0,
            floatingBarHeight: 0,
            inputBarHeight: composerHeight,
            writesScrollFlagsToViewModel: false
        )
        .task {
            // Once per appearance of this view: a document chat that has a stored session but nothing loaded yet
            // (a fresh VM from the cache) loads it, as the chat screen does on appear. A VM the chat already
            // loaded, or one mid-load or mid-run, is left alone.
            guard !didLoad else { return }
            didLoad = true
            guard vm.sessionId != nil, vm.messages.isEmpty, !vm.isLoadingSession, !vm.isProcessing else { return }
            await vm.loadSession()
        }
    }
}
