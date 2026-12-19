import SwiftUI

struct SessionList: View {
    let providers: [Provider]
    @State private var sessions: [SessionPreview]?
    private let muted = Color.white.opacity(0.64)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if providers.isEmpty {
                Text("Choose providers in Sidebar to see their sessions.").foregroundStyle(muted)
            } else if let sessions {
                if sessions.isEmpty {
                    Text("No local sessions in the last 24 hours.").foregroundStyle(muted)
                } else {
                    ForEach(sessions) { session in
                        sessionRow(session)
                        if session.id != sessions.last?.id { Divider() }
                    }
                }
            } else {
                ProgressView("Checking local sessions…").controlSize(.small)
            }
        }
        .font(.system(size: 12))
        .task(id: providers, priority: .utility) {
            sessions = nil
            guard !providers.isEmpty else { return }
            let history = SessionHistory()
            while !Task.isCancelled {
                let scan = Task.detached(priority: .utility) { try history.read(providers: providers) }
                let result = await withTaskCancellationHandler {
                    try? await scan.value
                } onCancel: {
                    scan.cancel()
                }
                guard !Task.isCancelled else { return }
                sessions = result ?? []
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
            }
        }
    }

    private func sessionRow(_ session: SessionPreview) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Mark(model: session.provider, size: 12)
                Text(session.provider.name)
                if let project = session.project, !project.isEmpty {
                    Text("· \(project)").lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(session.status.rawValue)
                    .foregroundStyle(session.status == .recent ? muted : session.provider.tint)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(muted)
            if let title = session.title {
                Text(title).fontWeight(.medium).lineLimit(2)
            }
            if let excerpt = session.excerpt, excerpt != session.title {
                Text(excerpt).foregroundStyle(muted).lineLimit(3)
            }
            HStack {
                if let activity = session.activity { Text(activity).lineLimit(1) }
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    let age = max(0, context.date.timeIntervalSince(session.updated))
                    Text(age < 60 ? "Just now" : session.updated.formatted(.relative(presentation: .named)))
                }
                .fixedSize()
            }
            .font(.system(size: 10)).foregroundStyle(muted)
        }
        .accessibilityElement(children: .combine)
    }
}
