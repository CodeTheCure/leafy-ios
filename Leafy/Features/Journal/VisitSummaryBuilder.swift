import CoreTransferable
import Foundation
import LeafyCore
import UniformTypeIdentifiers

// CONTRACT (owned by the Journal work; the assistant's `share_visit_summary` tool calls it).
// The last two weeks of symptoms + doses + questions → text and a US Letter PDF.

@MainActor
enum VisitSummaryBuilder {
    /// The summary snapshot for the 14 days ending at `now`. `focus` picks whose questions to include
    /// (default: the next upcoming appointment).
    static func summary(store: LeafyStore, now: Date = Date(), focus: Appointment? = nil) -> VisitSummary {
        VisitSummary.make(name: store.displayName, medications: store.medications, doseLogs: store.doseLogs,
                          symptoms: store.symptomLogs, appointments: store.appointments, now: now, focus: focus)
    }

    /// Plain-text summary (also used as the share-sheet text).
    static func text(store: LeafyStore, now: Date = Date()) -> String {
        summary(store: store, now: now).plainText
    }

    /// Writes a PDF to a temporary file and returns its URL.
    static func makePDF(store: LeafyStore, now: Date = Date()) throws -> URL {
        try VisitSummaryPDF.write(summary(store: store, now: now))
    }
}

/// Shares the summary as a PDF that is drawn only when the person actually shares it.
struct VisitSummaryShareItem: Transferable {
    var summary: VisitSummary

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { item in
            SentTransferredFile(try VisitSummaryPDF.write(item.summary))
        }
    }
}
