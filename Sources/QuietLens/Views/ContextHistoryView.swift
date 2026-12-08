import SwiftUI

struct ContextHistoryView: View {
    @EnvironmentObject private var model: QuietLensViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Request context").font(.system(size: 17, weight: .semibold))
                    Text("Recent prompts and answers used to inform later requests.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.summarizeContextHistory()
                } label: {
                    if model.isSummarizingContext {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Summarize", systemImage: "text.alignleft")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.contextHistory.isEmpty || model.isSummarizingContext || model.isBusy || !model.hasAPIKey)
                Button("Clear context", role: .destructive, action: model.clearContextHistory)
                    .disabled(model.contextHistory.isEmpty)
            }
            .padding(.bottom, 14)

            if let error = model.contextHistoryError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 10)
            }

            if model.contextHistory.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "text.bubble").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text("No request context yet").font(.system(size: 13, weight: .medium))
                    Text("Enable context in Settings and make a request to start this session’s history.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.contextHistory.reversed()) { record in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(record.kind == .summary ? "Context summary" : record.prompt)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(2)
                                Spacer(minLength: 12)
                                Text(record.createdAt, style: .time)
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                            }
                            if record.kind == .summary {
                                Text("Combines \(record.sourceRecordCount) request records")
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 9) {
                                    ForEach(summaryTopics(record.result)) { topic in
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(topic.title)
                                                .font(.system(size: 12, weight: .semibold))
                                            MarkdownTextView(markdown: topic.body, fontSize: 11)
                                        }
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            } else {
                                MarkdownTextView(markdown: record.result, fontSize: 12)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .listStyle(.inset)
            }

            Text("History is kept in memory for this app session and clears when QuietLens quits.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
        }
        .padding(20)
        .frame(minWidth: 620, minHeight: 420)
        .tint(.teal)
    }

    private func summaryTopics(_ markdown: String) -> [ContextSummaryTopic] {
        var topics: [ContextSummaryTopic] = []
        var title: String?
        var lines: [String] = []

        func finishTopic() {
            guard let title else { return }
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            topics.append(ContextSummaryTopic(title: title, body: body))
        }

        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## Topic:") {
                finishTopic()
                title = String(trimmed.dropFirst("## Topic:".count)).trimmingCharacters(in: .whitespaces)
                lines = []
            } else if trimmed.hasPrefix("## ") {
                finishTopic()
                title = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                lines = []
            } else {
                lines.append(line)
            }
        }
        finishTopic()
        return topics.isEmpty ? [ContextSummaryTopic(title: "Summary", body: markdown)] : topics
    }

}

private struct ContextSummaryTopic: Identifiable {
    let id = UUID()
    let title: String
    let body: String
}
