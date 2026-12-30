import Foundation
import CoreGraphics

// MARK: - Component & Shelf Models

struct ComponentItem: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var w: CGFloat
    var h: CGFloat
    var html: String
    var css: String
    var sectionId: String
    var sectionTitle: String
    var file: String?
    var isFolder: Bool
    var mtime: Double?

    var compositeKey: String { "\(sectionId)/\(id)" }

    /// Full standalone HTML document for offscreen snapshot or WKWebView piece rendering.
    func renderedDocument(darkBackdrop: Bool = true) -> String {
        let bg = darkBackdrop ? "transparent" : "transparent"
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <style>
        * { box-sizing: border-box; -webkit-user-select: none; user-select: none; }
        html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: \(bg); font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; }
        .pr-root { width: 100%; height: 100%; display: flex; align-items: stretch; justify-content: stretch; }
        .pr-root > * { max-width: 100%; max-height: 100%; }
        \(css)
        </style>
        </head>
        <body><div class="pr-root">\(html)</div></body>
        </html>
        """
    }
}

struct ShelfSection: Identifiable, Hashable {
    var id: String
    var title: String
    var css: String
    var isFolder: Bool
    var dir: String?
    var items: [ComponentItem]
}

// MARK: - Board Models (local to iPad)

struct BoardPiece: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var html: String
    var css: String
    var sectionId: String
    var file: String?
    var x: CGFloat
    var y: CGFloat
    var w: CGFloat
    var h: CGFloat
    var zIndex: Double
    var look: PieceLook? = nil   // restyle from the inspector (board only)

    func renderedDocument() -> String {
        """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <style>
        * { box-sizing: border-box; -webkit-user-select: none; user-scalable: none; pointer-events: none; }
        html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: transparent; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif; }
        .pr-root { width: 100%; height: 100%; }
        \(css)
        </style>
        </head>
        <body><div class="pr-root">\(html)</div></body>
        </html>
        """
    }
}

struct BoardState: Codable, Equatable {
    var pieces: [BoardPiece] = []
    var offsetX: CGFloat = 120
    var offsetY: CGFloat = 100
    var zoom: CGFloat = 1.0
    var snapToGrid: Bool = true
    var gridSize: CGFloat = 16
}

// MARK: - Drag Payload

struct ComponentDragPayload: Codable {
    var sectionId: String
    var itemId: String

    static let prefix = "playroom-component:"

    var encodedString: String {
        guard let data = try? JSONEncoder().encode(self),
              let str = String(data: data, encoding: .utf8) else { return "" }
        return Self.prefix + str
    }

    static func decode(_ string: String) -> ComponentDragPayload? {
        guard string.hasPrefix(prefix) else { return nil }
        let json = String(string.dropFirst(prefix.count))
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ComponentDragPayload.self, from: data)
    }
}

// MARK: - Collections

struct SmartCollection: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var query: String
    var pins: [String] = []
    var hidden: [String] = []
    var isAuto: Bool = false
    /// "kind" or "project" for auto-collections
    var autoType: String? = nil
    var autoValue: String? = nil
}

// MARK: - Auto-Sort & Classification (mirrors index.html)

enum PlayroomClassifier {
    static let kindOrder: [String] = [
        "Buttons", "Pills & tags", "Inputs", "Nav & bars", "Overlays", "Cards & tiles", "Other"
    ]

    private static let kindPatterns: [(String, NSRegularExpression)] = {
        let defs: [(String, String)] = [
            ("Buttons", #"\b(btn|button|cta)\b"#),
            ("Pills & tags", #"pill|chip|badge|\btag|segment"#),
            ("Inputs", #"input|field|search|composer|textarea|select|toggle|switch|slider"#),
            ("Nav & bars", #"\bnav|\btab|toolbar|header|footer|\bbar\b|menu|breadcrumb"#),
            ("Overlays", #"modal|sheet|dialog|toast|popover|alert|confirm|tooltip"#),
            ("Cards & tiles", #"card|tile|hero|bento|panel|widget|metric|stat|clock"#),
        ]
        return defs.compactMap { name, pat in
            (try? NSRegularExpression(pattern: pat, options: .caseInsensitive)).map { (name, $0) }
        }
    }()

    private static let projectPatterns: [(String, NSRegularExpression)] = {
        let defs: [(String, String)] = [
            ("Brain", #"brain"#),
            ("Scout", #"scout"#),
            ("Roundtable", #"roundtable"#),
            ("Site", #"\bsite\b|website"#),
            ("Wall HUD", #"\bwall\b"#),
            ("Icons", #"letter-dot|icons?\b"#),
            ("UI Kit", #"\bkit\b|primitives"#),
        ]
        return defs.compactMap { name, pat in
            (try? NSRegularExpression(pattern: pat, options: .caseInsensitive)).map { (name, $0) }
        }
    }()

    private static let classAttrRegex = try! NSRegularExpression(pattern: #"class="[^"]*""#, options: .caseInsensitive)

    static func kind(of item: ComponentItem) -> String {
        let nsHtml = item.html as NSString
        let matches = classAttrRegex.matches(in: item.html, range: NSRange(location: 0, length: nsHtml.length)).prefix(6)
        let classes = matches.map { nsHtml.substring(with: $0.range) }.joined(separator: " ")
        for source in [item.name, classes] {
            let ns = source as NSString
            let range = NSRange(location: 0, length: ns.length)
            for (kind, re) in kindPatterns {
                if re.firstMatch(in: source, range: range) != nil { return kind }
            }
        }
        return "Other"
    }

    static func project(of section: ShelfSection) -> String {
        if section.isFolder { return "Folder" }
        let ns = section.title as NSString
        let range = NSRange(location: 0, length: ns.length)
        for (proj, re) in projectPatterns {
            if re.firstMatch(in: section.title, range: range) != nil { return proj }
        }
        let cleaned = section.title.replacingOccurrences(of: "Zac · ", with: "")
        return cleaned.components(separatedBy: " · ").first ?? cleaned
    }

    static func autoSort(_ sections: [ShelfSection]) -> [ShelfSection] {
        let sortedSections = sections.sorted { a, b in
            let ra = (a.isFolder ? "0" : "1") + project(of: a).lowercased() + " " + a.title.lowercased()
            let rb = (b.isFolder ? "0" : "1") + project(of: b).lowercased() + " " + b.title.lowercased()
            return ra.localizedStandardCompare(rb) == .orderedAscending
        }
        return sortedSections.map { sec in
            var copy = sec
            copy.items.sort { a, b in
                let ka = kindOrder.firstIndex(of: kind(of: a)) ?? kindOrder.count
                let kb = kindOrder.firstIndex(of: kind(of: b)) ?? kindOrder.count
                if ka != kb { return ka < kb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return copy
        }
    }

    static func autoCollections(from sections: [ShelfSection]) -> [SmartCollection] {
        var kinds: [String: Set<String>] = [:]
        var projs: [String: Set<String>] = [:]
        for sec in sections {
            let pr = project(of: sec)
            for it in sec.items {
                let k = kind(of: it)
                if k != "Other" { kinds[k, default: []].insert(pr) }
                projs[pr, default: []].insert(sec.id)
            }
        }
        var out: [(SmartCollection, Int)] = []
        for (k, ps) in kinds where ps.count > 1 {
            let c = SmartCollection(id: "auto-k-\(slug(k))", name: k, query: "", isAuto: true, autoType: "kind", autoValue: k)
            out.append((c, items(in: c, from: sections).count))
        }
        for (pr, ss) in projs where ss.count > 1 {
            let c = SmartCollection(id: "auto-p-\(slug(pr))", name: pr, query: "", isAuto: true, autoType: "project", autoValue: pr)
            out.append((c, items(in: c, from: sections).count))
        }
        return out.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    static func items(in collection: SmartCollection, from sections: [ShelfSection]) -> [ComponentItem] {
        var result: [ComponentItem] = []
        let words = collection.query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        for sec in sections {
            for it in sec.items {
                if collection.isAuto {
                    if collection.autoType == "kind", kind(of: it) == collection.autoValue {
                        result.append(it)
                    } else if collection.autoType == "project", project(of: sec) == collection.autoValue {
                        result.append(it)
                    }
                    continue
                }
                let k = it.compositeKey
                if collection.hidden.contains(k) { continue }
                let hay = "\(it.name) \(sec.title) \(kind(of: it))".lowercased()
                if collection.pins.contains(k) || (!words.isEmpty && words.allSatisfy { hay.contains($0) }) {
                    result.append(it)
                }
            }
        }
        return result
    }

    static func slug(_ s: String) -> String {
        let lower = s.lowercased()
        let allowed = lower.map { ($0.isLetter || $0.isNumber) ? $0 : "-" }
        return String(allowed).replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

// MARK: - HTML Component File Parsing (matches mac/main.swift Folder enum)

enum ComponentFileParser {
    private static let styleRe = try! NSRegularExpression(pattern: #"<style[^>]*>([\s\S]*?)</style>"#, options: .caseInsensitive)
    private static let sizeRe = try! NSRegularExpression(pattern: #"playroom:\s*(\d+)\s*x\s*(\d+)"#, options: .caseInsensitive)

    static func parse(html raw: String, file: String, mtime: Double?) -> (css: String, body: String, w: CGFloat, h: CGFloat, name: String, dir: String) {
        let ns = raw as NSString
        let all = NSRange(location: 0, length: ns.length)
        let css = styleRe.matches(in: raw, range: all).map { ns.substring(with: $0.range(at: 1)) }.joined(separator: "\n")
        var w: CGFloat = 360
        var h: CGFloat = 220
        if let m = sizeRe.firstMatch(in: raw, range: all) {
            if let pw = Double(ns.substring(with: m.range(at: 1))), pw >= 40 { w = CGFloat(pw) }
            if let ph = Double(ns.substring(with: m.range(at: 2))), ph >= 40 { h = CGFloat(ph) }
        }
        let body = styleRe.stringByReplacingMatches(in: raw, range: all, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = file.split(separator: "/").map(String.init)
        let filename = parts.last ?? file
        let name = filename.hasSuffix(".html") ? String(filename.dropLast(5)) : filename
        let dir = parts.count > 1 ? parts.dropLast().joined(separator: "/") : ""
        return (css, body, w, h, name, dir)
    }

    static func serialize(body: String, css: String, w: CGFloat, h: CGFloat) -> String {
        var lines: [String] = ["<!-- playroom: \(Int(round(w)))x\(Int(round(h))) -->"]
        let trimmedCss = css.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCss.isEmpty {
            lines.append("<style>\n\(trimmedCss)\n</style>")
        }
        lines.append(body.trimmingCharacters(in: .whitespacesAndNewlines))
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Drift Report Analyzer (mirrors index.html driftReport)

struct DriftFlag: Identifiable {
    enum Kind: String, CaseIterable {
        case colours = "Colours"
        case corners = "Corners"
        case fonts = "One-off fonts"
    }
    let id = UUID()
    let kind: Kind
    let values: [String]
    let counts: [String: Int]
    let projects: [String]
    let locations: [String: [String]]
}

struct DriftReport {
    let projectScores: [(project: String, count: Int)]
    let flags: [DriftFlag]
}

enum DriftAnalyzer {
    private static let colorRe = try! NSRegularExpression(pattern: #"#[0-9a-f]{6}\b|#[0-9a-f]{3}\b|rgba?\([^)]*\)"#, options: .caseInsensitive)
    private static let fontRe = try! NSRegularExpression(pattern: #"font-family\s*:\s*([^;}"]+|"[^"]+"[^;}]*)"#, options: .caseInsensitive)
    private static let radiusRe = try! NSRegularExpression(pattern: #"border-radius\s*:\s*([\d.]+)px"#, options: .caseInsensitive)
    private static let nearDistance: Double = 14.0

    static func analyze(sections: [ShelfSection]) -> DriftReport {
        var colorUses: [String: Set<String>] = [:]
        var fontUses: [String: Set<String>] = [:]
        var radiusUses: [Double: Set<String>] = [:]

        for sec in sections {
            var chunks: [(String, String)] = [(sec.css, sec.title)]
            for it in sec.items {
                chunks.append((it.html, "\(sec.title) › \(it.name)"))
            }
            for (txt, whereLabel) in chunks {
                let ns = txt as NSString
                let range = NSRange(location: 0, length: ns.length)

                for m in colorRe.matches(in: txt, range: range) {
                    let raw = ns.substring(with: m.range)
                    if let hex = normalizeOpaqueHex(raw) {
                        colorUses[hex, default: []].insert(whereLabel)
                    }
                }
                for m in fontRe.matches(in: txt, range: range) {
                    let raw = ns.substring(with: m.range(at: 1))
                    let fam = raw.split(separator: ",").first.map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    } ?? ""
                    let low = fam.lowercased()
                    if !fam.isEmpty && !low.hasPrefix("var(") && !["inherit", "initial", "unset", "revert"].contains(low) {
                        fontUses[fam, default: []].insert(whereLabel)
                    }
                }
                for m in radiusRe.matches(in: txt, range: range) {
                    if let val = Double(ns.substring(with: m.range(at: 1))) {
                        radiusUses[val, default: []].insert(whereLabel)
                    }
                }
            }
        }

        var flags: [DriftFlag] = []
        let projOf: (String) -> String = { $0.components(separatedBy: " › ").first ?? $0 }

        // Colours
        let chromatic = colorUses.keys.filter { isChromatic($0) }.sorted {
            (colorUses[$0]?.count ?? 0) > (colorUses[$1]?.count ?? 0)
        }
        var seenColors: Set<String> = []
        for c in chromatic {
            if seenColors.contains(c) { continue }
            let near = chromatic.filter { $0 != c && !seenColors.contains($0) && rgbDist(c, $0) < nearDistance }
            if near.isEmpty { continue }
            let vals = [c] + near
            vals.forEach { seenColors.insert($0) }
            var counts: [String: Int] = [:]
            var locs: [String: [String]] = [:]
            var ps: Set<String> = []
            for v in vals {
                let s = colorUses[v] ?? []
                counts[v] = s.count
                locs[v] = Array(s).sorted()
                s.forEach { ps.insert(projOf($0)) }
            }
            flags.append(DriftFlag(kind: .colours, values: vals, counts: counts, projects: Array(ps).sorted(), locations: locs))
        }

        // Corners
        let radii = radiusUses.keys.filter { $0 > 0 && $0 < 40 }.sorted()
        var groupedRadii: Set<Double> = []
        for r in radii {
            if groupedRadii.contains(r) { continue }
            let group = radii.filter { $0 > r && $0 - r <= 2 }
            if !group.isEmpty {
                let vals = [r] + group
                vals.forEach { groupedRadii.insert($0) }
                let strVals = vals.map { formatPx($0) }
                var counts: [String: Int] = [:]
                var locs: [String: [String]] = [:]
                var ps: Set<String> = []
                for (num, sv) in zip(vals, strVals) {
                    let s = radiusUses[num] ?? []
                    counts[sv] = s.count
                    locs[sv] = Array(s).sorted()
                    s.forEach { ps.insert(projOf($0)) }
                }
                flags.append(DriftFlag(kind: .corners, values: strVals, counts: counts, projects: Array(ps).sorted(), locations: locs))
            }
        }

        // One-off fonts
        for f in fontUses.keys.sorted() {
            let s = fontUses[f] ?? []
            let ps = Set(s.map(projOf))
            if ps.count == 1 && s.count == 1 {
                flags.append(DriftFlag(kind: .fonts, values: [f], counts: [f: 1], projects: Array(ps), locations: [f: Array(s)]))
            }
        }

        var scores: [String: Int] = Dictionary(uniqueKeysWithValues: sections.map { ($0.title, 0) })
        for f in flags {
            for p in f.projects { scores[p, default: 0] += 1 }
        }
        let sortedScores = scores.map { (project: $0.key, count: $0.value) }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.project < $1.project
        }
        return DriftReport(projectScores: sortedScores, flags: flags)
    }

    private static func formatPx(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(v))px" : String(format: "%.1fpx", v)
    }

    private static func normalizeOpaqueHex(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            if hex.count == 6 { return "#" + hex }
            if hex.count == 3 {
                let chars = Array(hex)
                return "#\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
            }
            return nil
        }
        if s.hasPrefix("rgb") {
            let nums = s.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            guard nums.count >= 3 else { return nil }
            if nums.count >= 4 && nums[3] < 0.999 { return nil }
            let r = min(255, max(0, Int(round(nums[0]))))
            let g = min(255, max(0, Int(round(nums[1]))))
            let b = min(255, max(0, Int(round(nums[2]))))
            return String(format: "#%02x%02x%02x", r, g, b)
        }
        return nil
    }

    private static func rgb(_ hex: String) -> (Double, Double, Double) {
        let h = String(hex.dropFirst())
        guard h.count == 6, let val = Int(h, radix: 16) else { return (0, 0, 0) }
        return (Double((val >> 16) & 0xFF), Double((val >> 8) & 0xFF), Double(val & 0xFF))
    }

    private static func isChromatic(_ hex: String) -> Bool {
        let (r, g, b) = rgb(hex)
        let mx = max(r, max(g, b)), mn = min(r, min(g, b))
        return (mx - mn) >= 40 && mx > 40 && mn < 235
    }

    private static func rgbDist(_ a: String, _ b: String) -> Double {
        let (r1, g1, b1) = rgb(a), (r2, g2, b2) = rgb(b)
        return sqrt((r1 - r2) * (r1 - r2) + (g1 - g2) * (g1 - g2) + (b1 - b2) * (b1 - b2))
    }
}
