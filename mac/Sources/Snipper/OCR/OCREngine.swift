import AppKit
import Vision

/// The capture modes of PowerToys Text Extractor (PowerOCR.Core/Models/OcrCaptureMode.cs).
enum OCRMode {
    case region, singleLine, table
    case word(CGPoint) // point in image pixels (top-left origin)
}

struct OCRWord {
    let text: String
    let box: CGRect // image pixels, top-left origin
}

struct OCRLine {
    let text: String
    let box: CGRect // image pixels, top-left origin
    let words: [OCRWord]
}

/// On-device OCR with Apple Vision (VNRecognizeTextRequest, accurate level).
enum OCREngine {
    static func supportedLanguages() -> [String] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        return (try? r.supportedRecognitionLanguages()) ?? ["en-US"]
    }

    /// The Mac's preferred languages that Vision can read, English first as a fallback.
    static func preferredRecognitionLanguages() -> [String] {
        let supported = supportedLanguages()
        var out: [String] = []
        for p in Locale.preferredLanguages {
            if let m = supported.first(where: { $0 == p || $0.hasPrefix(String(p.prefix(2))) }), !out.contains(m) { out.append(m) }
        }
        if out.isEmpty { out = ["en-US"] }
        return out
    }

    static func languageTitle(_ code: String) -> String {
        if code == "auto" { return "Automatic" }
        return Locale.current.localizedString(forIdentifier: code) ?? code
    }

    /// Recognises text lines in `image` (upscaled 1.5x when it fits, as PowerToys does with
    /// TextExtractorService.EnhancedScale).
    static func recognize(_ image: CGImage, technical: Bool? = nil, sourceScale: CGFloat = 1) async throws -> [OCRLine] {
        let s = AppSettings.shared
        let tech = technical ?? s.ocrTechnicalText
        // PowerToys enlarges by 1.5x whenever it fits. Tested on Retina samples: skipping it reads
        // terminal flags slightly better but dropped a lone "}" line, so the original rule is kept.
        let fits = CGFloat(max(image.width, image.height)) * Fluent.extractorUpscale <= 8000
        let upscale: CGFloat = fits ? Fluent.extractorUpscale : 1
        let input = upscale == 1 ? image : (scaled(image, by: upscale) ?? image)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = s.ocrLanguageCorrection && !tech
        if s.ocrLanguage == "auto" {
            if tech {
                // Guessing the language on code and terminals can pick a CJK model and turn
                // "-rw-r--r--" into kana; technical text uses the Mac's preferred languages instead.
                request.automaticallyDetectsLanguage = false
                request.recognitionLanguages = preferredRecognitionLanguages()
            } else {
                request.automaticallyDetectsLanguage = true
            }
        } else {
            request.recognitionLanguages = [s.ocrLanguage]
        }
        request.minimumTextHeight = 0
        let handler = VNImageRequestHandler(cgImage: input, options: [:])
        try handler.perform([request])
        let W = CGFloat(input.width), H = CGFloat(input.height)
        func toPixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * W / upscale, y: (1 - r.maxY) * H / upscale, width: r.width * W / upscale, height: r.height * H / upscale)
        }
        var lines: [OCRLine] = []
        for obs in request.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let text = cand.string
            var words: [OCRWord] = []
            text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { sub, range, _, _ in
                guard let sub, let b = try? cand.boundingBox(for: range)?.boundingBox else { return }
                words.append(OCRWord(text: sub, box: toPixels(b)))
            }
            lines.append(OCRLine(text: text, box: toPixels(obs.boundingBox), words: words))
        }
        return lines
    }

    static func scaled(_ image: CGImage, by f: CGFloat) -> CGImage? {
        let w = Int(CGFloat(image.width) * f), h = Int(CGFloat(image.height) * f)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    // MARK: Text reconstruction

    /// Groups recognised segments into visual rows (top to bottom, then left to right).
    static func rows(_ lines: [OCRLine]) -> [[OCRLine]] {
        let sorted = lines.sorted { $0.box.midY < $1.box.midY }
        var rows: [[OCRLine]] = []
        for l in sorted {
            if let last = rows.last, let ref = last.first {
                let overlap = min(ref.box.maxY, l.box.maxY) - max(ref.box.minY, l.box.minY)
                if overlap > 0.5 * min(ref.box.height, l.box.height) {
                    rows[rows.count - 1].append(l)
                    continue
                }
            }
            rows.append([l])
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    static func charWidth(_ lines: [OCRLine]) -> CGFloat {
        let widths = lines.compactMap { l -> CGFloat? in
            let n = l.text.count
            return n >= 3 ? l.box.width / CGFloat(n) : nil
        }.sorted()
        return widths.isEmpty ? 8 : widths[widths.count / 2]
    }

    /// Builds the clipboard text. Rows become lines; wide horizontal gaps and (in technical mode)
    /// left indentation become spaces; clearly larger vertical gaps keep a blank line.
    static func format(_ lines: [OCRLine], mode: OCRMode, technical: Bool) -> String {
        if case .word(let p) = mode {
            for l in lines { for w in l.words where w.box.insetBy(dx: -2, dy: -2).contains(p) { return w.text } }
            for l in lines where l.box.contains(p) { return l.text }
            return ""
        }
        let rws = rows(lines)
        guard !rws.isEmpty else { return "" }
        let cw = max(1, charWidth(lines))
        let heights = lines.map { $0.box.height }.sorted()
        let lineH = heights[heights.count / 2]
        let left = lines.map { $0.box.minX }.min() ?? 0

        var out: [String] = []
        var prevBottom: CGFloat?
        for row in rws {
            if let pb = prevBottom, let top = row.map({ $0.box.minY }).min(), top - pb > lineH * 1.2, mode != .singleLine {
                if case .table = mode {} else { out.append("") }
            }
            var text = ""
            switch mode {
            case .table:
                text = row.map { $0.text }.joined(separator: "\t")
            default:
                if technical {
                    let indent = Int(((row[0].box.minX - left) / cw).rounded())
                    text = String(repeating: " ", count: max(0, indent))
                }
                var lastMaxX: CGFloat?
                for seg in row {
                    if let lm = lastMaxX {
                        let gap = seg.box.minX - lm
                        let n = technical ? max(1, Int((gap / cw).rounded())) : 1
                        text += String(repeating: " ", count: n)
                    }
                    text += seg.text
                    lastMaxX = seg.box.maxX
                }
            }
            out.append(text)
            prevBottom = row.map { $0.box.maxY }.max()
        }
        var result = out.joined(separator: "\n")
        if case .singleLine = mode {
            result = result.replacingOccurrences(of: "\n", with: " ")
            while result.contains("  ") { result = result.replacingOccurrences(of: "  ", with: " ") }
        }
        // PowerToys trims the final text (OcrTextFormatter.FormatDocument ... .Trim()).
        if technical {
            return result.trimmingCharacters(in: .newlines)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension OCRMode: Equatable {
    static func == (a: OCRMode, b: OCRMode) -> Bool {
        switch (a, b) {
        case (.region, .region), (.singleLine, .singleLine), (.table, .table): return true
        case (.word(let p), .word(let q)): return p == q
        default: return false
        }
    }
}
