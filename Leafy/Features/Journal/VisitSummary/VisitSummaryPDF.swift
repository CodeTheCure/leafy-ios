import LeafyCore
import SwiftUI
import UIKit

/// Draws a `VisitSummary` as a clean US Letter PDF: readable type, page breaks, a small pixel Leafy
/// and the "not medical advice" footer on every page. Safe to call off the main actor.
enum VisitSummaryPDF {
    static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 54
    static let footerHeight: CGFloat = 28

    /// Every shared PDF lives here until the next launch, or until the data is removed.
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("VisitSummaries", isDirectory: true)
    }

    /// Renders and writes the PDF into a fresh temporary folder; returns the file URL.
    static func write(_ summary: VisitSummary) throws -> URL {
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let url = own.appendingPathComponent(summary.fileName)
        try render(summary).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return url
    }

    static func removeOldSummaries() {
        try? FileManager.default.removeItem(at: folder)
    }

    static func render(_ summary: VisitSummary) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: summary.title,
            kCGPDFContextCreator as String: "Leafy by Code the Cure",
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)
        return renderer.pdfData { context in
            var writer = VisitSummaryPDFWriter(context: context)
            writer.drawDocument(summary)
        }
    }
}

/// Print palette: the light "paper" tokens, resolved once.
private enum VisitSummaryPDFStyle {
    static func light(_ color: Color) -> UIColor {
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    }

    static let ink = light(.lfInk)
    static let muted = light(.lfInkMuted)
    static let accent = light(.lfAccent)
    static let hairline = light(.lfHairlineStrong)
    static let band = light(.lfSurface2)

    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight)
    }

    static func attributes(_ font: UIFont, _ color: UIColor, lineSpacing: CGFloat = 2,
                           alignment: NSTextAlignment = .left) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }
}

/// A tiny top-to-bottom layout engine with page breaks.
private struct VisitSummaryPDFWriter {
    typealias Style = VisitSummaryPDFStyle

    let context: UIGraphicsPDFRendererContext
    var y: CGFloat = 0
    var page = 0

    init(context: UIGraphicsPDFRendererContext) {
        self.context = context
    }

    private var left: CGFloat { VisitSummaryPDF.margin }
    private var width: CGFloat { VisitSummaryPDF.pageSize.width - VisitSummaryPDF.margin * 2 }
    private var bottom: CGFloat { VisitSummaryPDF.pageSize.height - VisitSummaryPDF.margin - VisitSummaryPDF.footerHeight }

    mutating func drawDocument(_ summary: VisitSummary) {
        startPage()
        drawHeader(summary)
        drawSymptoms(summary)
        drawMedications(summary)
        drawQuestions(summary)
        drawVisitNotes(summary)
    }

    // MARK: Pages

    private mutating func startPage() {
        context.beginPage()
        page += 1
        y = VisitSummaryPDF.margin
        drawFooter()
    }

    private mutating func ensure(_ height: CGFloat) {
        if y + height > bottom { startPage() }
    }

    private func drawFooter() {
        let footerY = VisitSummaryPDF.pageSize.height - VisitSummaryPDF.margin
        let rule = UIBezierPath(rect: CGRect(x: left, y: footerY - 10, width: width, height: 0.5))
        Style.hairline.setFill()
        rule.fill()
        let text = NSAttributedString(string: VisitSummary.footer, attributes: Style.attributes(Style.font(9), Style.muted))
        text.draw(in: CGRect(x: left, y: footerY - 4, width: width - 60, height: 14))
        let number = NSAttributedString(string: "Page \(page)",
                                        attributes: Style.attributes(Style.font(9), Style.muted, alignment: .right))
        number.draw(in: CGRect(x: left + width - 60, y: footerY - 4, width: 60, height: 14))
    }

    // MARK: Text

    private func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
    }

    /// Draws a paragraph at the cursor, moving to a new page first when it doesn't fit.
    private mutating func paragraph(_ string: String, font: UIFont, color: UIColor = Style.ink, indent: CGFloat = 0,
                                    after: CGFloat = 4) {
        let text = NSAttributedString(string: string, attributes: Style.attributes(font, color))
        let textWidth = width - indent
        let textHeight = height(of: text, width: textWidth)
        ensure(textHeight)
        text.draw(with: CGRect(x: left + indent, y: y, width: textWidth, height: textHeight),
                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        y += textHeight + after
    }

    private mutating func sectionTitle(_ title: String) {
        // Keep a heading with at least a couple of lines of its content.
        ensure(64)
        y += 10
        let text = NSAttributedString(string: title, attributes: Style.attributes(Style.font(15, .semibold), Style.ink))
        let textHeight = height(of: text, width: width)
        text.draw(in: CGRect(x: left, y: y, width: width, height: textHeight))
        y += textHeight + 4
        Style.accent.setFill()
        UIBezierPath(roundedRect: CGRect(x: left, y: y, width: 28, height: 2.5), cornerRadius: 1.25).fill()
        y += 12
    }

    // MARK: Sections

    private mutating func drawHeader(_ summary: VisitSummary) {
        let leafySize = CGSize(width: 48, height: 56)
        if let image = LeafyRenderer.image(pose: "holding-heart", scale: 8) {
            let cg = context.cgContext
            cg.saveGState()
            cg.interpolationQuality = .none
            UIImage(cgImage: image).draw(in: CGRect(x: left + width - leafySize.width, y: y, width: leafySize.width,
                                                    height: leafySize.height))
            cg.restoreGState()
        }
        let textWidth = width - leafySize.width - 16
        let title = NSAttributedString(string: summary.title, attributes: Style.attributes(Style.font(24, .semibold), Style.ink))
        let titleHeight = height(of: title, width: textWidth)
        title.draw(with: CGRect(x: left, y: y, width: textWidth, height: titleHeight),
                   options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        var cursor = y + titleHeight + 4
        let subtitle = NSAttributedString(string: summary.rangeText, attributes: Style.attributes(Style.font(12), Style.muted))
        let subtitleHeight = height(of: subtitle, width: textWidth)
        subtitle.draw(with: CGRect(x: left, y: cursor, width: textWidth, height: subtitleHeight),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        cursor += subtitleHeight + 2
        let made = "Prepared \(summary.to.formatted(date: .abbreviated, time: .shortened)) from the person's own Leafy journal."
        let madeText = NSAttributedString(string: made, attributes: Style.attributes(Style.font(10), Style.muted))
        let madeHeight = height(of: madeText, width: textWidth)
        madeText.draw(with: CGRect(x: left, y: cursor, width: textWidth, height: madeHeight),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        cursor += madeHeight
        y = max(cursor, y + leafySize.height) + 8
    }

    private mutating func drawSymptoms(_ summary: VisitSummary) {
        sectionTitle("Symptoms")
        guard !summary.symptoms.isEmpty else {
            paragraph("No symptoms logged in these two weeks.", font: Style.font(11), color: Style.muted)
            return
        }
        drawSymptomTable(summary.symptoms)
        let withNotes = summary.symptoms.filter { !$0.notes.isEmpty }
        guard !withNotes.isEmpty else { return }
        y += 8
        paragraph("Notes the person wrote", font: Style.font(11, .semibold), after: 4)
        for symptom in withNotes {
            for note in symptom.notes {
                paragraph("\(symptom.name), \(VisitSummary.shortDate(note.date)): “\(note.text)”",
                          font: Style.font(10.5), color: Style.muted, indent: 10, after: 3)
            }
        }
    }

    private mutating func drawSymptomTable(_ lines: [VisitSummary.SymptomLine]) {
        let columns: [(String, CGFloat, NSTextAlignment)] = [
            ("Symptom", 0.46, .left), ("Times", 0.14, .right), ("Average", 0.18, .right), ("Highest", 0.22, .right),
        ]
        func row(_ values: [String], font: UIFont, color: UIColor, band: Bool) -> CGFloat {
            let texts = zip(values, columns).map { value, column in
                NSAttributedString(string: value, attributes: Style.attributes(font, color, alignment: column.2))
            }
            let rowHeight = zip(texts, columns).map { text, column in
                height(of: text, width: width * column.1 - 12)
            }.max() ?? 14
            return rowHeight + 10
        }
        let header = ["Symptom", "Times", "Average", "Highest"]
        drawRow(header, columns: columns, font: Style.font(10, .semibold), color: Style.muted, band: false,
                height: row(header, font: Style.font(10, .semibold), color: Style.muted, band: false))
        for (index, line) in lines.enumerated() {
            let values = [line.name, "\(line.count)", "\(VisitSummary.number(line.average)) / 10",
                          "\(line.highest) \(Severity.word(for: line.highest).lowercased())"]
            let rowHeight = row(values, font: Style.font(11), color: Style.ink, band: index.isMultiple(of: 2))
            drawRow(values, columns: columns, font: Style.font(11), color: Style.ink, band: index.isMultiple(of: 2),
                    height: rowHeight)
        }
    }

    private mutating func drawRow(_ values: [String], columns: [(String, CGFloat, NSTextAlignment)], font: UIFont,
                                  color: UIColor, band: Bool, height rowHeight: CGFloat) {
        ensure(rowHeight)
        if band {
            Style.band.setFill()
            UIBezierPath(roundedRect: CGRect(x: left, y: y, width: width, height: rowHeight), cornerRadius: 4).fill()
        }
        var x = left
        for (value, column) in zip(values, columns) {
            let columnWidth = width * column.1
            let text = NSAttributedString(string: value, attributes: Style.attributes(font, color, alignment: column.2))
            text.draw(with: CGRect(x: x + 6, y: y + 5, width: columnWidth - 12, height: rowHeight - 10),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            x += columnWidth
        }
        y += rowHeight
    }

    private mutating func drawMedications(_ summary: VisitSummary) {
        sectionTitle("Medications")
        guard !summary.medications.isEmpty else {
            paragraph("No medications added.", font: Style.font(11), color: Style.muted)
            return
        }
        for medication in summary.medications {
            ensure(52)
            let name = medication.isActive ? medication.name : "\(medication.name) (stopped)"
            paragraph(name, font: Style.font(12, .semibold), after: 2)
            paragraph(medication.schedule, font: Style.font(11), color: Style.muted, after: 2)
            paragraph(VisitSummary.adherenceDetail(medication), font: Style.font(11), after: 2)
            if !medication.instructions.isEmpty {
                paragraph(medication.instructions, font: Style.font(10.5), color: Style.muted, after: 2)
            }
            if let refill = medication.refillNote {
                paragraph(refill, font: Style.font(10.5), color: Style.muted, after: 2)
            }
            y += 8
        }
    }

    private mutating func drawQuestions(_ summary: VisitSummary) {
        guard let appointment = summary.nextAppointment else {
            sectionTitle("Questions for the next appointment")
            paragraph("No upcoming appointment.", font: Style.font(11), color: Style.muted)
            return
        }
        sectionTitle("Questions to ask")
        paragraph(VisitSummary.appointmentHeading(appointment), font: Style.font(11), color: Style.muted, after: 6)
        if appointment.questions.isEmpty {
            paragraph("No questions added yet.", font: Style.font(11), color: Style.muted)
        }
        for (index, question) in appointment.questions.enumerated() {
            paragraph("\(index + 1).  \(question)", font: Style.font(11.5), indent: 4, after: 6)
        }
    }

    private mutating func drawVisitNotes(_ summary: VisitSummary) {
        guard !summary.visitNotes.isEmpty else { return }
        sectionTitle("Notes from recent visits")
        for note in summary.visitNotes {
            let who = note.provider.isEmpty ? "" : " with \(note.provider)"
            paragraph("\(VisitSummary.shortDate(note.date)), \(note.title)\(who)", font: Style.font(11, .semibold), after: 2)
            paragraph(note.notes, font: Style.font(11), color: Style.ink, indent: 4, after: 8)
        }
    }
}
