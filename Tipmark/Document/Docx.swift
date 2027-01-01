import UIKit

/// Documento Word scritto a mano: testo, stili, elenchi, tabelle, link e immagini.
@MainActor enum Docx {
    static func write(_ blocks: [Block], image: (BlobID) -> Data? = { _ in nil }) throws -> Data {
        var body = "", rels = "", media: [(name: String, data: Data)] = [], relation = 2, nums: [Int: Int] = [:], restarts: [Int] = []
        func relate(_ type: String, _ target: String, external: Bool = false) -> String {
            relation += 1
            rels += "<Relationship Id=\"rId\(relation)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(type)\" Target=\"\(esc(target))\"\(external ? " TargetMode=\"External\"" : "")/>"
            return "rId\(relation)"
        }
        func run(_ t: String, _ props: String = "") -> String {
            "<w:r>" + (props.isEmpty ? "" : "<w:rPr>\(props)</w:rPr>") + t.split(separator: "\n", omittingEmptySubsequences: false).map { "<w:t xml:space=\"preserve\">\(esc(String($0)))</w:t>" }.joined(separator: "<w:br/>") + "</w:r>"
        }
        func inline(_ t: String) -> String {
            Inline.runs(t).map { r in
                var p = ""
                if r.link != nil { p += "<w:rStyle w:val=\"Hyperlink\"/>" }
                if r.style.contains(.code) { p += "<w:rFonts w:ascii=\"Courier New\" w:hAnsi=\"Courier New\" w:cs=\"Courier New\"/>" }
                if r.style.contains(.bold) { p += "<w:b/>" }; if r.style.contains(.italic) { p += "<w:i/>" }; if r.style.contains(.strike) { p += "<w:strike/>" }
                guard let l = r.link, let u = Links.url(l) else { return run(r.text, p) }
                return "<w:hyperlink r:id=\"\(relate("hyperlink", u.absoluteString, external: true))\">" + run(r.text, p) + "</w:hyperlink>"
            }.joined()
        }
        func par(_ inside: String, _ props: String = "") -> String { "<w:p>" + (props.isEmpty ? "" : "<w:pPr>\(props)</w:pPr>") + inside + "</w:p>" }
        func style(_ s: String) -> String { "<w:pStyle w:val=\"\(s)\"/>" }
        func list(_ num: Int, _ level: Int) -> String { style("ListParagraph") + "<w:numPr><w:ilvl w:val=\"\(min(level, 8))\"/><w:numId w:val=\"\(num)\"/></w:numPr>" }
        func picture(_ d: Data, _ alt: String, points: CGSize? = nil) -> String? {
            guard let im = UIImage(data: d), im.size.width > 0, im.size.height > 0 else { return nil }
            let png = d.starts(with: [0x89, 0x50]), jpg = d.starts(with: [0xFF, 0xD8])
            guard let data = png || jpg ? d : im.jpegData(compressionQuality: 0.9) else { return nil }
            let n = media.count + 1, name = "immagine\(n).\(png ? "png" : "jpg")"
            media.append(("word/media/" + name, data))
            let size = points ?? im.size, k = min(1, 450 / size.width, 640 / size.height), w = Int(size.width * k * 12700), h = Int(size.height * k * 12700)
            return "<w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\(w)\" cy=\"\(h)\"/><wp:docPr id=\"\(n)\" name=\"Immagine \(n)\" descr=\"\(esc(alt))\"/><a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:nvPicPr><pic:cNvPr id=\"\(n)\" name=\"\(name)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\(relate("image", "media/" + name))\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
        }
        for (b, n) in zip(blocks, Block.numbers(blocks)) {
            switch b.kind {
            case .heading(let l): body += par(inline(b.text), style("Heading\(l)"))
            case .paragraph: body += par(inline(b.text))
            case .bullet: body += par(inline(b.text), list(1, b.indent))
            case .numbered:
                // Ogni elenco che riparte da 1 ha la sua numerazione.
                if n == 1 { restarts.append(min(b.indent, 8)); nums[b.indent] = restarts.count + 1 }
                body += par(inline(b.text), list(nums[b.indent] ?? 1, b.indent))
            case .task(let done): body += par(run(done ? "☑ " : "☐ ") + inline(b.text), style("ListParagraph") + "<w:ind w:left=\"\((b.indent + 1) * 360)\" w:hanging=\"360\"/>")
            case .quote: body += par(inline(b.text), style("Quote"))
            case .code: body += par(run(b.text), style("Code"))
            case .equation:
                let im = ObjectRenderer.latex(b.text, size: 16, color: .black)
                body += par(im.flatMap { i in i.pngData().flatMap { picture($0, b.text, points: i.size) } } ?? run(b.text), im == nil ? style("Code") : "<w:jc w:val=\"center\"/>")
            case .rule: body += par("", "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"999999\"/></w:pBdr>")
            case .table(let rows):
                guard let w = rows.map(\.count).max(), w > 0 else { continue }
                let side = ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"999999\"/>" }.joined()
                body += "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:tblBorders>\(side)</w:tblBorders></w:tblPr><w:tblGrid>" + String(repeating: "<w:gridCol w:w=\"\(9026 / w)\"/>", count: w) + "</w:tblGrid>"
                for (i, r) in rows.enumerated() {
                    body += "<w:tr>" + (0..<w).map { c in "<w:tc><w:tcPr><w:tcW w:w=\"\(9026 / w)\" w:type=\"dxa\"/></w:tcPr>" + par(run(c < r.count ? r[c] : "", i == 0 ? "<w:b/>" : "")) + "</w:tc>" }.joined() + "</w:tr>"
                }
                body += "</w:tbl>" + par("")
            case .image(let i):
                if let p = i.flatMap(image).flatMap({ picture($0, Inline.plain(b.text)) }) { body += par(p) }
                if !b.text.isEmpty { body += par(inline(b.text), style("Caption")) }
            }
        }
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>", w = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"", office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let document = head + "<w:document \(w) xmlns:r=\"\(office)\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"><w:body>\(body)<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>"
        let types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>" + ["document.main": "document", "styles": "styles", "numbering": "numbering"].sorted { $0.key < $1.key }.map { "<Override PartName=\"/word/\($0.value).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.\($0.key)+xml\"/>" }.joined() + "</Types>"
        let relsHead = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        let levels = { (f: (Int) -> String) in (0..<9).map { "<w:lvl w:ilvl=\"\($0)\"><w:start w:val=\"1\"/>\(f($0))<w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(($0 + 1) * 360)\" w:hanging=\"360\"/></w:pPr></w:lvl>" }.joined() }
        let numbering = head + "<w:numbering \(w)><w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"hybridMultilevel\"/>" + levels { _ in "<w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"•\"/>" } + "</w:abstractNum><w:abstractNum w:abstractNumId=\"1\"><w:multiLevelType w:val=\"hybridMultilevel\"/>" + levels { "<w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%\($0 + 1).\"/>" } + "</w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>" + restarts.enumerated().map { "<w:num w:numId=\"\($0 + 2)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"\($1)\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>" }.joined() + "</w:numbering>"
        func st(_ id: String, _ name: String, _ p: String, _ r: String, type: String = "paragraph") -> String { "<w:style w:type=\"\(type)\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/>" + (type == "paragraph" ? "<w:basedOn w:val=\"Normal\"/>" : "") + (p.isEmpty ? "" : "<w:pPr>\(p)</w:pPr>") + (r.isEmpty ? "" : "<w:rPr>\(r)</w:rPr>") + "</w:style>" }
        let titles = [(1, 36), (2, 28), (3, 24)].map { st("Heading\($0)", "heading \($0)", "<w:keepNext/><w:spacing w:before=\"280\" w:after=\"80\"/><w:outlineLvl w:val=\"\($0 - 1)\"/>", "<w:b/><w:sz w:val=\"\($1)\"/>") }.joined()
        let styles = head + "<w:styles \(w)><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:cs=\"Calibri\"/><w:sz w:val=\"22\"/><w:lang w:val=\"it-IT\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"120\" w:line=\"264\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style>" + titles
            + st("ListParagraph", "List Paragraph", "<w:spacing w:after=\"40\"/>", "") + st("Quote", "Quote", "<w:pBdr><w:left w:val=\"single\" w:sz=\"18\" w:space=\"10\" w:color=\"BBBBBB\"/></w:pBdr><w:ind w:left=\"360\"/>", "<w:color w:val=\"555555\"/>")
            + st("Code", "Code", "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F2F2F2\"/>", "<w:rFonts w:ascii=\"Courier New\" w:hAnsi=\"Courier New\" w:cs=\"Courier New\"/><w:sz w:val=\"20\"/>") + st("Caption", "caption", "", "<w:color w:val=\"555555\"/><w:sz w:val=\"18\"/>")
            + st("Hyperlink", "Hyperlink", "", "<w:color w:val=\"0563C1\"/><w:u w:val=\"single\"/>", type: "character") + "</w:styles>"
        return Zip.write([
            ("[Content_Types].xml", types), ("_rels/.rels", relsHead + "<Relationship Id=\"rId1\" Type=\"\(office)/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
            ("word/document.xml", document), ("word/_rels/document.xml.rels", relsHead + "<Relationship Id=\"rId1\" Type=\"\(office)/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId2\" Type=\"\(office)/numbering\" Target=\"numbering.xml\"/>" + rels + "</Relationships>"),
            ("word/styles.xml", styles), ("word/numbering.xml", numbering),
        ].map { ($0.0, Data($0.1.utf8)) } + media)
    }
    /// XML valido anche con caratteri di controllo incollati per sbaglio.
    private static func esc(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\t" })).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
