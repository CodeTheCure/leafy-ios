import LeafyCore
import SwiftUI

/// Chat tab: the list of conversations with Leafy, opening into one conversation.
struct ChatView: View {
    @Environment(LeafyStore.self) private var store
    @Environment(AppModel.self) private var model
    @State private var knowledge = ChatKnowledge()
    @State private var pendingDelete: ChatSession?

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.chatPath) {
            Group {
                if store.chats.isEmpty {
                    ScrollView {
                        EmptyStateView(pose: "think-question",
                                       message: "Ask Leafy about your notes, facts, documents and health journal. Answers show where they came from.",
                                       actionTitle: "Start a chat", action: newChat)
                        NotADoctorFooter().padding(.horizontal, LeafySpacing.l)
                    }
                } else {
                    sessionList
                }
            }
            .leafyScreenBackground()
            .navigationTitle("Chat")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: newChat) {
                        Image(systemName: "square.and.pencil")
                            .frame(minWidth: LeafySpacing.target, minHeight: LeafySpacing.target)
                    }
                    .accessibilityLabel("New chat")
                }
            }
            .navigationDestination(for: ChatRoute.self) { route in
                ChatConversationView(sessionId: route.id, store: store, knowledge: knowledge)
            }
        }
        .confirmationDialog("Delete this chat?", isPresented: deleteBinding, titleVisibility: .visible,
                            presenting: pendingDelete) { session in
            Button("Delete “\(session.title)”", role: .destructive) { store.delete(session) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The conversation is removed from this iPhone and your synced devices. Your notes and journal stay as they are.")
        }
        .onAppear {
            knowledge.refresh(store: store)
            openRequestedChat()
        }
        .onChange(of: model.openChatId) { _, _ in openRequestedChat() }
        .onChange(of: store.revision) { _, _ in knowledge.refresh(store: store) }
    }

    private var sessionList: some View {
        List {
            Section {
                ForEach(store.chats) { session in
                    NavigationLink(value: ChatRoute(id: session.id)) {
                        ChatSessionRow(session: session)
                    }
                    .listRowBackground(Color.lfSurface1)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { pendingDelete = session } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) { pendingDelete = session } label: {
                            Label("Delete chat", systemImage: "trash")
                        }
                    }
                }
            } footer: {
                NotADoctorFooter().padding(.top, LeafySpacing.l)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func newChat() {
        model.chatPath = [ChatRoute(id: LeafyIds.make())]
    }

    private func openRequestedChat() {
        guard let id = model.openChatId else { return }
        model.openChatId = nil
        model.chatPath = [ChatRoute(id: id.isEmpty ? LeafyIds.make() : id)]
    }
}

/// A conversation to open (an id that may not be saved yet — new chats are saved on the first message).
struct ChatRoute: Hashable {
    var id: String
}

struct ChatSessionRow: View {
    var session: ChatSession

    var body: some View {
        HStack(spacing: LeafySpacing.m) {
            IconChip(systemName: "bubble.left.and.text.bubble.right")
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.lfBody.weight(.medium))
                    .foregroundStyle(Color.lfInk)
                    .lineLimit(2)
                if let preview {
                    Text(preview)
                        .font(.footnote)
                        .foregroundStyle(Color.lfInkMuted)
                        .lineLimit(2)
                }
                Text(session.updatedAt, format: .relative(presentation: .named))
                    .font(.footnote)
                    .foregroundStyle(Color.lfInkFaint)
            }
        }
        .frame(minHeight: LeafySpacing.target)
        .accessibilityElement(children: .combine)
    }

    private var preview: String? {
        guard let last = session.messages.last else { return nil }
        return ChatPrompt.truncate(last.content, max: 100)
    }
}

#Preview {
    ChatView().notesPreviewEnvironment()
}
