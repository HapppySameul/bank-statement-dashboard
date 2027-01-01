import Foundation
import PDFKit
import Vision

enum ScannedStatement {
    static func literalRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        return request
    }

    // Vision runs locally. Request literal text, not autocorrected financial
    // tokens. An uncertain number stops reconciliation rather than changing it.
    static func lines(_ page: PDFPage, number: Int) throws -> [PDFStatementLayout.Line] {
        let rect = page.bounds(for: .mediaBox)
        guard rect.width > 0, rect.height > 0 else { throw ImportError.noText(number) }
        let size = rect.applying(CGAffineTransform(scaleX: 2300 / rect.height, y: 2300 / rect.height)).size
        guard size.width.isFinite, size.width <= 4200 else { throw ImportError.noText(number) }
        let thumbnail = page.thumbnail(of: size, for: .mediaBox)
        #if os(iOS)
        let source = thumbnail.cgImage
        #else
        let source = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        guard let source else { throw ImportError.noText(number) }
        let request = literalRequest()
        request.recognitionLanguages = ["en-AU", "en-US"]
        do { try VNImageRequestHandler(cgImage: source, options: [:]).perform([request]) }
        catch { throw ImportError.noText(number) }
        var words: [PDFStatementLayout.Word] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            for token in candidate.string.split(whereSeparator: \.isWhitespace) {
                if candidate.confidence < 0.85, token.contains(where: \.isNumber) {
                    throw ImportError.missing("a confidently readable number in the scan on page \(number)")
                }
                guard let region = try? candidate.boundingBox(for: token.startIndex..<token.endIndex) else {
                    throw ImportError.noText(number)
                }
                let box = region.boundingBox
                words.append(.init(text: String(token), left: box.minX * rect.width,
                                   right: box.maxX * rect.width, y: box.midY * rect.height))
            }
        }
        // Image PDFs can store a full page in pixels instead of points.
        let lineTolerance = max(4, rect.height * 4 / 842)
        var rows: [[PDFStatementLayout.Word]] = []
        for word in words.sorted(by: { $0.y > $1.y }) {
            if let previous = rows.last?.first, previous.y - word.y <= lineTolerance {
                rows[rows.count - 1].append(word)
            } else { rows.append([word]) }
        }
        guard !rows.isEmpty else { throw ImportError.noText(number) }
        return rows.map { .init(words: $0.sorted { $0.left < $1.left }) }
    }
}
