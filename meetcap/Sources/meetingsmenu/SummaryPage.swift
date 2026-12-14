import Foundation
import Markdown

/// Turns a summary into a web page. What people said on a call ends up in the summary, so HTML in it is shown as
/// text, images are not loaded, and only web and mail links work.
enum SummaryPage {
    static func html(markdown: String) -> String {
        var renderer = Renderer()
        let body = renderer.visit(Document(parsing: markdown, options: .disableSmartOpts))
        return """
            <!DOCTYPE html>
            <html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
            <style>\(css)</style></head>
            <body><main>
            \(body)</main></body></html>
            """
    }

    static func isSafeLink(_ url: URL?) -> Bool {
        ["http", "https", "mailto"].contains(url?.scheme?.lowercased())
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let css = """
        :root { color-scheme: light dark; --text: #1d1d1f; --muted: #6e6e73; --line: #d9d9de; --fill: #f5f5f7; --page: #fff; --link: #0062cc; }
        @media (prefers-color-scheme: dark) {
          :root { --text: #ececee; --muted: #a0a0a6; --line: #3c3c40; --fill: #2a2a2d; --page: #1e1e20; --link: #5eaaff; }
        }
        body { margin: 0; background: var(--page); color: var(--text); font: 15px/1.6 -apple-system, sans-serif; }
        main { max-width: 660px; margin: 0 auto; padding: 32px 36px 56px; overflow-wrap: break-word; }
        h1, h2, h3, h4 { line-height: 1.3; text-wrap: balance; }
        h1 { font-size: 26px; margin: 0 0 24px; }
        h2 { font-size: 18px; margin: 30px 0 8px; padding-top: 18px; border-top: 1px solid var(--line); }
        h3, h4 { font-size: 15px; margin: 22px 0 6px; }
        h1 + h2 { border-top: 0; padding-top: 0; margin-top: 0; }
        p { margin: 0 0 12px; }
        ul, ol { margin: 0 0 12px; padding-left: 22px; }
        li { margin: 5px 0; }
        li::marker { color: var(--muted); }
        li > p { margin: 0 0 6px; }
        li.task { list-style: none; margin-left: -22px; }
        a { color: var(--link); }
        code { font: 13px ui-monospace, monospace; background: var(--fill); border-radius: 4px; padding: 1px 5px; }
        pre { background: var(--fill); border-radius: 8px; padding: 12px 14px; overflow-x: auto; }
        pre code { background: none; padding: 0; }
        blockquote { margin: 0 0 12px; padding-left: 14px; border-left: 3px solid var(--line); color: var(--muted); }
        table { border-collapse: collapse; margin: 0 0 14px; display: block; overflow-x: auto; }
        th, td { border-bottom: 1px solid var(--line); padding: 6px 14px 6px 0; text-align: left; vertical-align: top; }
        hr { border: 0; border-top: 1px solid var(--line); margin: 24px 0; }
        """
}

private struct Renderer: MarkupVisitor {
    mutating func inner(_ markup: any Markup) -> String {
        var out = ""
        for child in markup.children { out += visit(child) }
        return out
    }

    mutating func wrap(_ tag: String, _ markup: any Markup) -> String { "<\(tag)>\(inner(markup))</\(tag)>" }

    mutating func defaultVisit(_ markup: any Markup) -> String { inner(markup) }

    // Blocks
    mutating func visitHeading(_ heading: Heading) -> String { wrap("h\(heading.level)", heading) + "\n" }
    mutating func visitParagraph(_ paragraph: Paragraph) -> String { wrap("p", paragraph) + "\n" }
    mutating func visitBlockQuote(_ quote: BlockQuote) -> String { wrap("blockquote", quote) + "\n" }
    mutating func visitUnorderedList(_ list: UnorderedList) -> String { wrap("ul", list) + "\n" }
    mutating func visitOrderedList(_ list: OrderedList) -> String { "<ol start=\"\(list.startIndex)\">\(inner(list))</ol>\n" }
    mutating func visitThematicBreak(_ rule: ThematicBreak) -> String { "<hr>\n" }
    mutating func visitHTMLBlock(_ html: HTMLBlock) -> String { "<p>\(SummaryPage.escape(html.rawHTML))</p>\n" }
    mutating func visitCodeBlock(_ code: CodeBlock) -> String { "<pre><code>\(SummaryPage.escape(code.code))</code></pre>\n" }

    mutating func visitListItem(_ item: ListItem) -> String {
        // A one-paragraph item needs no <p>, which would space the list out.
        let only = item.childCount == 1 ? item.child(at: 0) as? Paragraph : nil
        let body = only.map { inner($0) } ?? inner(item)
        guard let checkbox = item.checkbox else { return "<li>\(body)</li>" }
        return "<li class=\"task\">\(checkbox == .checked ? "☑" : "☐") \(body)</li>"
    }

    mutating func visitTable(_ table: Table) -> String { wrap("table", table) + "\n" }
    mutating func visitTableHead(_ head: Table.Head) -> String {
        var cells = ""
        for cell in head.cells { cells += wrap("th", cell) }
        return "<thead><tr>\(cells)</tr></thead>"
    }
    mutating func visitTableBody(_ body: Table.Body) -> String { wrap("tbody", body) }
    mutating func visitTableRow(_ row: Table.Row) -> String { wrap("tr", row) }
    mutating func visitTableCell(_ cell: Table.Cell) -> String { wrap("td", cell) }

    // Inline
    mutating func visitText(_ text: Text) -> String { SummaryPage.escape(text.string) }
    mutating func visitInlineCode(_ code: InlineCode) -> String { "<code>\(SummaryPage.escape(code.code))</code>" }
    mutating func visitInlineHTML(_ html: InlineHTML) -> String { SummaryPage.escape(html.rawHTML) }
    mutating func visitEmphasis(_ emphasis: Emphasis) -> String { wrap("em", emphasis) }
    mutating func visitStrong(_ strong: Strong) -> String { wrap("strong", strong) }
    mutating func visitStrikethrough(_ strike: Strikethrough) -> String { wrap("del", strike) }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) -> String { "\n" }
    mutating func visitLineBreak(_ lineBreak: LineBreak) -> String { "<br>" }

    mutating func visitLink(_ link: Link) -> String {
        guard let target = link.destination, SummaryPage.isSafeLink(URL(string: target)) else { return inner(link) }
        return "<a href=\"\(SummaryPage.escape(target))\">\(inner(link))</a>"
    }
}
