import UIKit

// Draws a Lawn Bros invoice / receipt on one US Letter page, as a PDF or an image.
// Plain UIKit drawing so the PDF and the image are identical. The page is a printed document,
// so it uses fixed print colours (white paper) rather than the app's light / dark tokens.

enum LBInvoiceRenderer {
    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let margin: CGFloat = 48

    private static let ink = UIColor(white: 0.1, alpha: 1)
    private static let muted = UIColor(white: 0.42, alpha: 1)
    private static let rule = UIColor(white: 0.86, alpha: 1)
    private static let brand = UIColor(red: 0.18, green: 0.46, blue: 0.27, alpha: 1)

    static func pdf(_ d: LBInvoiceDocument, before: UIImage?, after: UIImage?) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "Lawn Bros \(d.kind) \(d.number)",
            kCGPDFContextCreator as String: "Forge",
        ]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { ctx in
            ctx.beginPage()
            draw(d, before: before, after: after)
        }
    }

    static func image(_ d: LBInvoiceDocument, before: UIImage?, after: UIImage?, scale: CGFloat = 2) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: page.size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(page)
            draw(d, before: before, after: after)
        }
    }

    // MARK: Drawing

    @discardableResult
    private static func text(_ s: String, _ font: UIFont, _ color: UIColor, x: CGFloat, y: CGFloat, width: CGFloat,
                             align: NSTextAlignment = .left) -> CGFloat {
        guard !s.isEmpty else { return 0 }
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineBreakMode = .byWordWrapping
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
        let h = ceil(a.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        a.draw(with: CGRect(x: x, y: y, width: width, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return h
    }

    private static func line(y: CGFloat) {
        rule.setFill()
        UIRectFill(CGRect(x: margin, y: y, width: page.width - margin * 2, height: 0.75))
    }

    private static func dateText(_ day: String) -> String {
        guard let d = LawnBrosLogic.date(fromDay: day) else { return day }
        return d.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private static func drawPhoto(_ img: UIImage, in r: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        UIBezierPath(roundedRect: r, cornerRadius: 10).addClip()
        let s = img.size
        if s.width > 0 && s.height > 0 {
            let k = max(r.width / s.width, r.height / s.height)
            let w = s.width * k, h = s.height * k
            img.draw(in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
        }
        ctx.restoreGState()
    }

    private static func draw(_ d: LBInvoiceDocument, before: UIImage?, after: UIImage?) {
        let W = page.width - margin * 2
        var y = margin

        // Header: wordmark left, document info right.
        let leafConfig = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        if let leaf = UIImage(systemName: "leaf.fill", withConfiguration: leafConfig)?.withTintColor(brand, renderingMode: .alwaysOriginal) {
            leaf.draw(in: CGRect(x: margin, y: y + 2, width: 26, height: 26 * leaf.size.height / max(1, leaf.size.width)))
        }
        text("Lawn Bros", .systemFont(ofSize: 24, weight: .bold), ink, x: margin + 34, y: y, width: 260)
        text("Hoover, AL · \(LBConst.phone)", .systemFont(ofSize: 10), muted, x: margin + 34, y: y + 32, width: 260)

        let rightX = margin + W - 240
        var ry = y
        ry += text(d.kind, .systemFont(ofSize: 22, weight: .semibold), d.paid ? brand : ink, x: rightX, y: ry, width: 240, align: .right) + 2
        ry += text("No. \(d.number)", .systemFont(ofSize: 10), muted, x: rightX, y: ry, width: 240, align: .right) + 1
        ry += text("Issued \(dateText(d.issued))", .systemFont(ofSize: 10), muted, x: rightX, y: ry, width: 240, align: .right) + 1
        if !d.serviceDate.isEmpty {
            ry += text("Service date \(dateText(d.serviceDate))", .systemFont(ofSize: 10), muted, x: rightX, y: ry, width: 240, align: .right)
        }
        y = max(y + 56, ry) + 24

        // Bill to.
        y += text(d.paid ? "Received from" : "Bill to", .systemFont(ofSize: 9, weight: .medium), muted, x: margin, y: y, width: W) + 3
        y += text(d.customer.isEmpty ? "Customer" : d.customer, .systemFont(ofSize: 13, weight: .semibold), ink, x: margin, y: y, width: W) + 2
        if !d.address.isEmpty { y += text(d.address, .systemFont(ofSize: 10.5), ink, x: margin, y: y, width: W) + 1 }
        if !LawnBrosLogic.digits(d.phone).isEmpty { y += text(LawnBrosLogic.formatPhone(d.phone), .systemFont(ofSize: 10.5), ink, x: margin, y: y, width: W) }
        y += 22

        // Lines.
        let qtyW: CGFloat = 50, amtW: CGFloat = 100
        let descW = W - qtyW - amtW
        let head = UIFont.systemFont(ofSize: 9, weight: .medium)
        text("Description", head, muted, x: margin, y: y, width: descW)
        text("Qty", head, muted, x: margin + descW, y: y, width: qtyW, align: .right)
        text("Amount", head, muted, x: margin + descW + qtyW, y: y, width: amtW, align: .right)
        y += 16
        line(y: y)
        y += 8
        let body = UIFont.systemFont(ofSize: 11)
        for l in d.lines.prefix(14) {
            let h = text(l.name.isEmpty ? "Service" : l.name, body, ink, x: margin, y: y, width: descW - 8)
            text(LBInvoiceLogic.qtyText(l.qty), body, ink, x: margin + descW, y: y, width: qtyW, align: .right)
            text(LBInvoiceLogic.money(l.total), body, ink, x: margin + descW + qtyW, y: y, width: amtW, align: .right)
            y += max(h, 14) + 8
        }
        line(y: y)
        y += 10
        let totalFont = UIFont.systemFont(ofSize: 13, weight: .semibold)
        text("Total", totalFont, ink, x: margin + descW - 120, y: y, width: 120 + qtyW, align: .right)
        y += text(LBInvoiceLogic.money(d.total), totalFont, ink, x: margin + descW + qtyW, y: y, width: amtW, align: .right) + 6
        let status = d.paid ? "Paid in full. Thank you." : "Amount due \(LBInvoiceLogic.money(d.total))"
        y += text(status, .systemFont(ofSize: 10.5, weight: .medium), d.paid ? brand : ink, x: margin, y: y, width: W, align: .right) + 18

        // Note.
        let note = d.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            y += text("Note", .systemFont(ofSize: 9, weight: .medium), muted, x: margin, y: y, width: W) + 3
            y += text(note, .systemFont(ofSize: 10.5), ink, x: margin, y: y, width: W) + 18
        }

        // Before / after.
        let footerY = page.height - margin - 14
        let slots: [(String, UIImage?)] = [("Before", before), ("After", after)]
        var photos: [(String, UIImage)] = []
        for s in slots { if let img = s.1 { photos.append((s.0, img)) } }
        if !photos.isEmpty {
            let gap: CGFloat = 16
            let w = photos.count == 2 ? (W - gap) / 2 : min(W, 300)
            let available = footerY - 16 - (y + 16)
            let h = min(w * 0.8, available)
            if h > 80 {
                for (i, p) in photos.enumerated() {
                    let x = margin + CGFloat(i) * (w + gap)
                    text(p.0, .systemFont(ofSize: 9, weight: .medium), muted, x: x, y: y, width: w)
                    drawPhoto(p.1, in: CGRect(x: x, y: y + 16, width: w, height: h))
                }
            }
        }

        text("Thanks for choosing Lawn Bros. Reviews help a ton: \(LBConst.reviewLink)", .systemFont(ofSize: 8.5), muted,
             x: margin, y: footerY, width: W, align: .center)
    }
}
