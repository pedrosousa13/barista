import AppKit

/// The menu bar glyphs people can pick from. Each is drawn on an 18 pt
/// grid from SVG-style path data, as a template image so macOS tints it for
/// light and dark menu bars. `.classic` keeps the SF Symbols cup.
enum GlyphStyle: String, CaseIterable, Identifiable {
    case demitasse, classic, jug, takeaway, overhead

    static let standard: GlyphStyle = .demitasse

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .demitasse: return "Demitasse"
        case .classic: return "Classic cup"
        case .jug: return "Milk jug"
        case .takeaway: return "Takeaway"
        case .overhead: return "From above"
        }
    }

    /// Path data on an 18 × 18 grid, drawn to share one baseline (y 15.4 to
    /// 16) and one stroke weight. `body` is filled while Barista holds the
    /// Mac awake and outlined otherwise; `holes` cut into the filled body;
    /// `solids` are always filled and `strokes` always outlined.
    struct Shapes {
        var body: String
        var holes: String? = nil
        var solids: [String] = []
        var strokes: [String] = []
    }

    var shapes: Shapes? {
        switch self {
        case .classic:
            return nil
        case .demitasse:
            return Shapes(body: "M3.6 6.4 H12.4 V8.6 C12.4 11.6 10.6 13.4 8 13.4 C5.4 13.4 3.6 11.6 3.6 8.6 Z",
                          strokes: ["M12.3 7.6 H13.2 C14.6 7.6 15.4 8.4 15.4 9.6 C15.4 10.8 14.4 11.6 13 11.6 H12",
                                    "M2.2 15.6 H15.8"])
        case .jug:
            return Shapes(body: "M5.4 4.2 H11.8 L12.1 4.6 C12.4 8.4 13.4 11.8 13.4 13.8 C13.4 15 12.6 15.8 11.4 15.8 H6.6 C5.4 15.8 4.6 15 4.6 13.8 C4.6 11.8 5.4 9.2 5.6 7 C5.2 6.2 4.6 5.6 4 5.3 C3.6 5 3.8 4.6 4.2 4.5 C4.6 4.3 5 4.2 5.4 4.2 Z",
                          strokes: ["M12.2 6.6 C15 6.6 15.8 9 15.8 10 C15.8 11.6 14.6 12.6 13.1 12.8"])
        case .takeaway:
            return Shapes(body: "M4.4 6 H13.6 L12.4 15.2 C12.3 15.7 11.9 16 11.4 16 H6.6 C6.1 16 5.7 15.7 5.6 15.2 Z",
                          holes: "M5 8.8 H13 L12.6 11.8 H5.4 Z",
                          solids: ["M3.6 4 C3.6 3.4 4 3 4.6 3 H13.4 C14 3 14.4 3.4 14.4 4 V5.2 H3.6 Z"])
        case .overhead:
            return Shapes(body: "M8.2 3.4 C11.29 3.4 13.8 5.91 13.8 9 C13.8 12.09 11.29 14.6 8.2 14.6 C5.11 14.6 2.6 12.09 2.6 9 C2.6 5.91 5.11 3.4 8.2 3.4 Z",
                          holes: "M8.2 11.3 C5.7 9.5 6.2 6.9 8.2 8.2 C10.2 6.9 10.7 9.5 8.2 11.3 Z",
                          strokes: ["M14 9 H16.4"])
        }
    }
}

/// How the glyph looks: outlined when idle, filled while holding the Mac
/// awake, dimmed with pause bars while paused.
enum GlyphState {
    case idle, active, paused
}

enum GlyphRenderer {
    private static var cache: [String: NSImage] = [:]

    /// A template image for the menu bar, or nil for `.classic`, which uses SF Symbols.
    /// Glyphs are drawn on an 18 pt grid but scaled here to the optical size
    /// of the menu bar's own icons: about 15 pt tall, up to 20 pt wide,
    /// centred. Strokes keep one weight whatever the scale.
    static let targetHeight: CGFloat = 15
    static let maxWidth: CGFloat = 20
    static let strokeWidth: CGFloat = 1.5

    static func image(_ style: GlyphStyle, _ state: GlyphState) -> NSImage? {
        guard let shapes = style.shapes else { return nil }
        let key = "\(style.rawValue).\(state)"
        if let cached = cache[key] { return cached }

        let all = [shapes.body] + (shapes.holes.map { [$0] } ?? []) + shapes.solids + shapes.strokes
        var bounds = all.map { SVGPath.bezier($0).bounds }.reduce(CGRect.null) { $0.union($1) }
        bounds = bounds.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        let scale = min(targetHeight / bounds.height, maxWidth / bounds.width)
        let glyphWidth = max(18, (bounds.width * scale).rounded(.up))
        let height: CGFloat = 18
        var transform = AffineTransform(translationByX: (glyphWidth - bounds.width * scale) / 2,
                                        byY: (height - bounds.height * scale) / 2)
        transform.scale(scale)
        transform.translate(x: -bounds.minX, y: -bounds.minY)
        func path(_ data: String) -> NSBezierPath {
            let path = SVGPath.bezier(data)
            path.transform(using: transform)
            return path
        }

        let width = state == .paused ? glyphWidth + 7 : glyphWidth
        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            // Paused dims the whole glyph once, so overlapping strokes do not darken.
            let context = NSGraphicsContext.current?.cgContext
            if state == .paused {
                context?.setAlpha(0.5)
                context?.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            NSColor.black.set()
            let body = path(shapes.body)
            if state == .active {
                if let holes = shapes.holes { body.append(path(holes)) }
                body.windingRule = .evenOdd
                body.fill()
            } else {
                stroke(body)
            }
            shapes.solids.forEach { path($0).fill() }
            shapes.strokes.forEach { stroke(path($0)) }
            if state == .paused {
                context?.endTransparencyLayer()
                context?.setAlpha(1)
                NSColor.black.set()
                for x in [glyphWidth + 2.5, glyphWidth + 5.5] {
                    let bar = NSBezierPath()
                    bar.move(to: NSPoint(x: x, y: 5.5))
                    bar.line(to: NSPoint(x: x, y: 12.5))
                    bar.lineWidth = 1.7
                    bar.lineCapStyle = .round
                    bar.stroke()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Barista"
        cache[key] = image
        return image
    }

    private static func stroke(_ path: NSBezierPath) {
        path.lineWidth = strokeWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
}

/// A minimal SVG path reader for the absolute commands the glyphs use:
/// M, L, H, V, C, Q and Z.
enum SVGPath {
    enum Command: Equatable {
        case move(CGPoint), line(CGPoint), cubic(CGPoint, CGPoint, CGPoint), close
    }

    static func commands(_ data: String) -> [Command] {
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for char in data {
            if char.isLetter {
                flush(); tokens.append(String(char))
            } else if char == " " || char == "," {
                flush()
            } else if char == "-", !number.isEmpty, number.last != "e" {
                flush(); number.append(char)
            } else {
                number.append(char)
            }
        }
        flush()

        var result: [Command] = []
        var index = 0
        var current = CGPoint.zero
        var start = CGPoint.zero
        var verb = ""
        func next() -> CGFloat {
            defer { index += 1 }
            return index < tokens.count ? CGFloat(Double(tokens[index]) ?? 0) : 0
        }
        func point() -> CGPoint { CGPoint(x: next(), y: next()) }
        while index < tokens.count {
            if let first = tokens[index].first, first.isLetter {
                verb = tokens[index]
                index += 1
            }
            switch verb {
            case "M":
                current = point(); start = current
                result.append(.move(current))
                verb = "L"   // further pairs after M are lines
            case "L":
                current = point(); result.append(.line(current))
            case "H":
                current = CGPoint(x: next(), y: current.y); result.append(.line(current))
            case "V":
                current = CGPoint(x: current.x, y: next()); result.append(.line(current))
            case "C":
                let c1 = point(), c2 = point(), end = point()
                current = end; result.append(.cubic(c1, c2, end))
            case "Q":
                let control = point(), end = point()
                let c1 = CGPoint(x: current.x + 2 / 3 * (control.x - current.x), y: current.y + 2 / 3 * (control.y - current.y))
                let c2 = CGPoint(x: end.x + 2 / 3 * (control.x - end.x), y: end.y + 2 / 3 * (control.y - end.y))
                current = end; result.append(.cubic(c1, c2, end))
            case "Z":
                current = start; result.append(.close)
                verb = ""   // a stray number after Z is skipped, never looped on
            default:
                index += 1   // unsupported command: skip its token
            }
        }
        return result
    }

    static func bezier(_ data: String) -> NSBezierPath {
        let path = NSBezierPath()
        for command in commands(data) {
            switch command {
            case .move(let p): path.move(to: p)
            case .line(let p): path.line(to: p)
            case .cubic(let c1, let c2, let p): path.curve(to: p, controlPoint1: c1, controlPoint2: c2)
            case .close: path.close()
            }
        }
        return path
    }
}
