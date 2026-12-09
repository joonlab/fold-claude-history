import SwiftUI

// core Markdown.kt 를 옮긴 작은 렌더러 — setext 제목 없음, 표는 가로 스크롤, 원문 HTML 은 글자 그대로.

enum MdBlock: Hashable {
    case heading(Int, String), para(String), code(String, String), quote(String)
    case listItem(Int, String, String), table([String], [[String]]), rule
}

private let FENCE = NSRegularExpression("^\\s*(```|~~~)\\s*([\\w+#.-]*)")
private let HEAD = NSRegularExpression("^(#{1,6})\\s+(.*?)\\s*#*\\s*$")
private let RULE = NSRegularExpression("^\\s*([-*_])(\\s*\\1){2,}\\s*$")
private let TSEP = NSRegularExpression("^\\s*\\|?\\s*:?-{2,}:?\\s*(\\|\\s*:?-{2,}:?\\s*)*\\|?\\s*$")
private let QUOTE = NSRegularExpression("^\\s*>\\s?(.*)$")
private let LIST = NSRegularExpression("^(\\s*)([-*+]|\\d{1,3}[.)])\\s+(.*)$")

private func whole(_ re: NSRegularExpression, _ s: String) -> Bool {
    guard let m = re.first(s) else { return false }
    return m.range.location == 0 && m.range.length == (s as NSString).length
}

func parseMarkdown(_ src: String) -> [MdBlock] {
    let lines = src.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var out: [MdBlock] = []
    var para = ""
    func flush() { if !para.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.para(para.trimmingCharacters(in: .whitespacesAndNewlines))) }; para = "" }
    var i = 0
    while i < lines.count {
        let l = lines[i]
        if let f = FENCE.first(l), f.range.location == 0 {
            flush()
            let mark = f.group(1, in: l) ?? "```"
            var body: [String] = []
            i += 1
            while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(mark) { body.append(lines[i]); i += 1 }
            out.append(.code(f.group(2, in: l) ?? "", body.joined(separator: "\n")))
            i += 1; continue
        }
        if l.trimmingCharacters(in: .whitespaces).isEmpty { flush(); i += 1; continue }
        if let h = HEAD.first(l) { flush(); out.append(.heading((h.group(1, in: l) ?? "#").count, h.group(2, in: l) ?? "")); i += 1; continue }
        if whole(RULE, l) { flush(); out.append(.rule); i += 1; continue }
        if l.contains("|") && i + 1 < lines.count && whole(TSEP, lines[i + 1]) {
            flush()
            let head = cells(l)
            var rows: [[String]] = []
            i += 2
            while i < lines.count && lines[i].contains("|") && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty { rows.append(cells(lines[i])); i += 1 }
            out.append(.table(head, rows)); continue
        }
        if let q = QUOTE.first(l) {
            flush()
            var sb = q.group(1, in: l) ?? ""
            i += 1
            while i < lines.count, let m = QUOTE.first(lines[i]) { sb += "\n" + (m.group(1, in: lines[i]) ?? ""); i += 1 }
            out.append(.quote(sb)); continue
        }
        if let li = LIST.first(l) {
            flush()
            let indent = (li.group(1, in: l) ?? "").replacingOccurrences(of: "\t", with: "    ").count / 2
            let m = li.group(2, in: l) ?? "-"
            var sb = li.group(3, in: l) ?? ""
            i += 1
            while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty && lines[i].hasPrefix("  ") && LIST.first(lines[i]) == nil {
                sb += "\n" + lines[i].trimmingCharacters(in: .whitespaces); i += 1
            }
            out.append(.listItem(min(indent, 4), m.first!.isNumber ? m : "•", sb)); continue
        }
        if !para.isEmpty { para += "\n" }
        para += l
        i += 1
    }
    flush()
    return out
}

private func cells(_ l: String) -> [String] {
    var s = l.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("|") { s.removeFirst() }
    if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
    return NSRegularExpression("(?<!\\\\)\\|").replace(s, "\u{1}").components(separatedBy: "\u{1}")
        .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
}

private let INLINE = NSRegularExpression(
    "(`+)(.+?)\\1" +
    "|\\*\\*(.+?)\\*\\*" +
    "|~~(.+?)~~" +
    "|\\[([^\\]]+)]\\((https?://[^)\\s]+)\\)" +
    "|(?<![\\w*])\\*(?![\\s*])(.+?)(?<![\\s*])\\*(?![\\w*])" +
    "|(https?://[^\\s<>()\\[\\]`]+[^\\s<>()\\[\\]`.,;:!?'\"])")

struct InlineStyle { var bold = false, italic = false, strike = false }

/// 줄 안의 강조·코드·링크 → AttributedString.
func inlineMarkdown(_ s: String, size: Double, accent: Color = H.accent, codeBg: Color = H.panel2, st: InlineStyle = InlineStyle()) -> AttributedString {
    var out = AttributedString()
    func plain(_ t: String) -> AttributedString {
        var a = AttributedString(t)
        var f = Font.system(size: size, weight: st.bold ? .bold : .regular)
        if st.italic { f = f.italic() }
        a.font = f
        if st.strike { a.strikethroughStyle = .single }
        return a
    }
    let ns = s as NSString
    var at = 0
    for m in INLINE.all(s) {
        if m.range.location > at { out += plain(ns.substring(with: NSRange(location: at, length: m.range.location - at))) }
        if let c = m.group(2, in: s) {
            var a = AttributedString(c); a.font = .system(size: size * 0.92, design: .monospaced); a.backgroundColor = codeBg; out += a
        } else if let b = m.group(3, in: s) {
            var x = st; x.bold = true; out += inlineMarkdown(b, size: size, accent: accent, codeBg: codeBg, st: x)
        } else if let k = m.group(4, in: s) {
            var x = st; x.strike = true; out += inlineMarkdown(k, size: size, accent: accent, codeBg: codeBg, st: x)
        } else if let t = m.group(5, in: s), let u = m.group(6, in: s) {
            var a = plain(t); a.link = URL(string: u); a.foregroundColor = accent; a.underlineStyle = .single; out += a
        } else if let it = m.group(7, in: s) {
            var x = st; x.italic = true; out += inlineMarkdown(it, size: size, accent: accent, codeBg: codeBg, st: x)
        } else if let u = m.group(8, in: s) {
            var a = plain(u); a.link = URL(string: u); a.foregroundColor = accent; a.underlineStyle = .single; out += a
        }
        at = m.range.location + m.range.length
    }
    if at < ns.length { out += plain(ns.substring(from: at)) }
    return out
}

/// 찾기어 강조 — 글자에만 배경. terms 는 소문자.
func highlight(_ a: AttributedString, _ terms: [String], bg: Color) -> AttributedString {
    if terms.isEmpty { return a }
    let text = String(a.characters)
    let lo = text.lowercased()
    if lo.count != text.count { return a }
    var b = a
    for t in terms where !t.isEmpty {
        var from = lo.startIndex
        while let r = lo.range(of: t, range: from..<lo.endIndex) {
            let s = lo.distance(from: lo.startIndex, to: r.lowerBound), n = lo.distance(from: r.lowerBound, to: r.upperBound)
            let i0 = b.characters.index(b.startIndex, offsetBy: s), i1 = b.characters.index(i0, offsetBy: n)
            b[i0..<i1].backgroundColor = bg
            from = r.upperBound
        }
    }
    return b
}

func plainHL(_ s: String, _ terms: [String], size: Double, bg: Color = H.findBg) -> AttributedString {
    var a = AttributedString(s); a.font = .system(size: size)
    return highlight(a, terms, bg: bg)
}

struct MarkdownText: View {
    let text: String
    var color: Color = H.text
    var size: Double = 14
    var terms: [String] = []
    @State private var blocks: [MdBlock] = []
    @State private var parsedFor: String?

    var body: some View {
        let bs = parsedFor == text ? blocks : parseMarkdown(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(bs.enumerated()), id: \.offset) { _, b in block(b) }
        }
        .onAppear { if parsedFor != text { blocks = parseMarkdown(text); parsedFor = text } }
        .onChange(of: text) { _, t in blocks = parseMarkdown(t); parsedFor = t }
    }

    private func il(_ s: String, _ sz: Double) -> AttributedString { highlight(inlineMarkdown(s, size: sz), terms, bg: H.findBg) }

    @ViewBuilder private func block(_ b: MdBlock) -> some View {
        switch b {
        case .heading(let lv, let t):
            Text(il(t, size * (lv == 1 ? 1.3 : lv == 2 ? 1.2 : lv == 3 ? 1.1 : 1))).bold().foregroundStyle(color).padding(.top, 4)
        case .para(let t):
            Text(il(t, size)).foregroundStyle(color).lineSpacing(size * 0.4)
        case .code(_, let t):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(highlight({ var a = AttributedString(t); a.font = .system(size: size * 0.86, design: .monospaced); return a }(), terms, bg: H.findBg))
                    .foregroundStyle(color).fixedSize().padding(.horizontal, 10).padding(.vertical, 8)
            }
            .background(H.panel2, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(H.border, lineWidth: 1))
        case .quote(let t):
            HStack(spacing: 10) {
                Rectangle().fill(H.border).frame(width: 3)
                Text(il(t, size)).foregroundStyle(H.dim)
            }.fixedSize(horizontal: false, vertical: true)
        case .listItem(let ind, let mk, let t):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(mk).font(.system(size: size)).foregroundStyle(H.dim).frame(width: mk == "•" ? 16 : 26, alignment: .leading)
                Text(il(t, size)).foregroundStyle(color)
            }.padding(.leading, CGFloat(ind * 14))
        case .table(let head, let rows):
            let n = max(head.count, rows.map(\.count).max() ?? 0)
            let all = [head] + rows
            let widths: [CGFloat] = (0..<n).map { k in
                let longest = all.map { r in k < r.count ? r[k].reduce(0) { $0 + ($1.unicodeScalars.first!.value >= 0x1100 ? 2 : 1) } : 0 }.max() ?? 0
                return CGFloat(min(300, max(48, longest * 7 + 20)))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(all.enumerated()), id: \.offset) { ri, r in
                        HStack(spacing: 0) {
                            ForEach(0..<n, id: \.self) { k in
                                Text(il(k < r.count ? r[k] : "", size * 0.9)).fontWeight(ri == 0 ? .semibold : .regular)
                                    .foregroundStyle(color).frame(width: widths[k], alignment: .leading)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .frame(maxHeight: .infinity, alignment: .topLeading)
                                    .border(H.border, width: 0.5)
                            }
                        }.fixedSize(horizontal: false, vertical: true)
                        .background(ri == 0 ? H.panel2 : Color.clear)
                    }
                }.overlay(RoundedRectangle(cornerRadius: 6).stroke(H.border, lineWidth: 1))
            }
        case .rule:
            Rectangle().fill(H.border).frame(height: 1).padding(.vertical, 4)
        }
    }
}
