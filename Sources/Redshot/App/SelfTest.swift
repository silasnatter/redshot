import AppKit

/// `Redshot --selftest out.png` renders every annotation type and an effect into a PNG (no GUI, no permissions).
@MainActor
enum SelfTest {
    static func run(output: String) {
        let w = 800, h = 500
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let g = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1),
                                                     CGColor(srgbRed: 0.9, green: 0.9, blue: 0.95, alpha: 1)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: h), options: [])
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSAttributedString(string: "TOP-LEFT secret@example.com", attributes: [.font: NSFont.boldSystemFont(ofSize: 40)])
            .draw(at: CGPoint(x: 20, y: CGFloat(h) - 70))
        NSGraphicsContext.current = nil

        let doc = EditorDocument(image: ctx.makeImage()!, scale: 2, title: "test")
        @discardableResult
        func add(_ t: Tool, _ a: CGPoint, _ b: CGPoint, _ mod: (inout Style) -> Void = { _ in }) -> Element {
            var s = Style.defaults(for: t)
            mod(&s)
            let e = Element.make(tool: t, at: a, style: s)!
            e.creationDrag(to: b, constrain: false)
            e.normalize()
            doc.elements.append(e)
            return e
        }
        add(.rectangle, CGPoint(x: 10, y: 60), CGPoint(x: 120, y: 120))
        add(.ellipse, CGPoint(x: 140, y: 60), CGPoint(x: 220, y: 120)) { $0.fillColor = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 0.4) }
        add(.arrow, CGPoint(x: 240, y: 200), CGPoint(x: 380, y: 70)) { $0.arrowHeads = .both }
        let fh = add(.freehand, CGPoint(x: 20, y: 150), CGPoint(x: 40, y: 170))
        for i in 0..<30 { fh.creationDrag(to: CGPoint(x: 40 + Double(i) * 4, y: 170 + sin(Double(i) / 3) * 15), constrain: false) }
        (add(.text, CGPoint(x: 20, y: 190), CGPoint(x: 200, y: 230)) as! TextElement).text = "Hello Redshot"
        (add(.bubble, CGPoint(x: 250, y: 140), CGPoint(x: 390, y: 190)) as! BubbleElement).text = "Bubble!"
        for i in 0..<3 {
            doc.elements.append(CounterElement(center: CGPoint(x: 30 + Double(i) * 40, y: 235), style: Style.defaults(for: .counter)))
        }
        add(.highlight, CGPoint(x: 8, y: 2), CGPoint(x: 130, y: 30))
        add(.obfuscate, CGPoint(x: 200, y: 2), CGPoint(x: 395, y: 32))
        add(.highlight, CGPoint(x: 300, y: 200), CGPoint(x: 390, y: 245)) { $0.highlight = .magnify }
        doc.crop(to: CGRect(x: 0, y: 0, width: 400, height: 248))

        let img = doc.render()!
        let torn = ImageEffect.tornEdges.apply(to: img, scale: 2, color: Palette.red, width: 2)!
        try! Output.encode(torn, scale: 2, format: .png, quality: 1)!.write(to: URL(fileURLWithPath: output))
        print("ok", torn.width, torn.height,
              Output.filename(pattern: Prefs.defaultPattern, title: "Safari: a/b", date: Date(), consumeNumber: false))
    }
}
