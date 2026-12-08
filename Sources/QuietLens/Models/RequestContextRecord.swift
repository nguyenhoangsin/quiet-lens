import Foundation

struct RequestContextRecord: Identifiable, Equatable {
    enum Kind: Equatable { case request, summary }

    let id: UUID
    let createdAt: Date
    let kind: Kind
    let prompt: String
    let result: String
    /// Number of original request records represented by this row.
    let sourceRecordCount: Int

    init(prompt: String, result: String, createdAt: Date = Date()) {
        id = UUID()
        self.createdAt = createdAt
        kind = .request
        self.prompt = prompt
        self.result = result
        sourceRecordCount = 1
    }

    private init(summary: String, sourceRecordCount: Int, createdAt: Date = Date()) {
        id = UUID()
        self.createdAt = createdAt
        kind = .summary
        prompt = "Summary of request history"
        result = summary
        self.sourceRecordCount = sourceRecordCount
    }

    static func summary(_ text: String, sourceRecordCount: Int) -> Self {
        Self(summary: text, sourceRecordCount: sourceRecordCount)
    }

    var contextText: String {
        switch kind {
        case .request:
            return "Request: \(prompt)\nResult: \(result)"
        case .summary:
            return "Summary of \(sourceRecordCount) earlier requests:\n\(result)"
        }
    }
}
