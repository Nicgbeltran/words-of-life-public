// What a facsimile PDF holds, as PDFKit (the app's reader) sees it: its page count, each page's
// label, its outline, and each page's text layer (the scan's OCR, where it has one), as JSON for
// server/facsimiles.py to build its index from. The text is only ever used to find where things
// are (a Greek word's page, a paragraph's page); it isn't shown or stored as the book's words.
//
//     swift scripts/facsimile_pages.swift BOOK.pdf > BOOK.pages.json
//     swift scripts/facsimile_pages.swift --outline-only BOOK.pdf
import Foundation
import PDFKit

let args = Array(CommandLine.arguments.dropFirst())
let outlineOnly = args.contains("--outline-only")
guard let path = args.last(where: { !$0.hasPrefix("--") }), let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
    FileHandle.standardError.write("usage: swift scripts/facsimile_pages.swift [--outline-only] BOOK.pdf\n".data(using: .utf8)!)
    exit(2)
}

func outline(_ node: PDFOutline, depth: Int, into out: inout [[String: Any]]) {
    for i in 0..<node.numberOfChildren {
        guard let child = node.child(at: i) else { continue }
        var item: [String: Any] = ["title": child.label ?? "", "depth": depth]
        if let page = child.destination?.page { item["page"] = doc.index(for: page) }
        out.append(item)
        outline(child, depth: depth + 1, into: &out)
    }
}

var items: [[String: Any]] = []
if let root = doc.outlineRoot { outline(root, depth: 0, into: &items) }
var result: [String: Any] = ["pages": doc.pageCount, "outline": items]
var labels: [String] = [], texts: [String] = []
for i in 0..<doc.pageCount {
    let page = doc.page(at: i)
    labels.append(page?.label ?? "")
    if !outlineOnly { texts.append(page?.string ?? "") }
}
result["labels"] = labels
if !outlineOnly { result["text"] = texts }
let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
FileHandle.standardOutput.write(data)
