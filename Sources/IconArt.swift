import AppKit

/// 웃는 노트북 그림. 좌표는 1254px 원본 그림 기준이며 y는 아래로 커진다.
enum IconArt {
    private static let bounds = CGRect(x: 216, y: 308, width: 772, height: 632)

    private static func draw(in rect: CGRect, color: NSColor, _ c: CGContext) {
        c.saveGState()
        let k = min(rect.width / bounds.width, rect.height / bounds.height)
        c.translateBy(x: rect.midX, y: rect.midY)
        c.scaleBy(x: k, y: -k)
        c.translateBy(x: -bounds.midX, y: -bounds.midY)
        c.setStrokeColor(color.cgColor); c.setFillColor(color.cgColor)
        c.setLineCap(.round); c.setLineJoin(.round)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ w: CGFloat, _ pts: CGPoint...) {
            c.setLineWidth(w); c.beginPath(); c.addLines(between: pts); c.strokePath()
        }
        // 반짝임
        line(37, p(349, 328), p(366, 371)); line(37, p(267, 390), p(301, 415)); line(36, p(235, 480), p(277, 482))
        // 화면
        c.setLineWidth(40); c.beginPath()
        c.move(to: p(343, 829))
        c.addArc(tangent1End: p(343, 445), tangent2End: p(626, 445), radius: 58)
        c.addArc(tangent1End: p(909, 445), tangent2End: p(909, 829), radius: 58)
        c.addLine(to: p(909, 829)); c.strokePath()
        // 본체
        c.beginPath(); c.move(to: p(626, 829))
        c.addLine(to: p(918, 829))
        c.addArc(tangent1End: p(1000, 918), tangent2End: p(626, 918), radius: 28)
        c.addArc(tangent1End: p(250, 918), tangent2End: p(334, 829), radius: 28)
        c.addLine(to: p(334, 829)); c.closePath(); c.strokePath()
        c.beginPath(); c.move(to: p(534, 905))
        c.addArc(tangent1End: p(542, 872), tangent2End: p(626, 872), radius: 16)
        c.addArc(tangent1End: p(710, 872), tangent2End: p(718, 905), radius: 16)
        c.addLine(to: p(718, 905)); c.closePath(); c.fillPath()
        // 눈
        for x: CGFloat in [536, 687] {
            c.setLineWidth(26); c.beginPath(); c.move(to: p(x - 31, 627))
            c.addCurve(to: p(x + 31, 627), control1: p(x - 18, 596), control2: p(x + 18, 596)); c.strokePath()
        }
        // 심박 모양 입
        c.setLineWidth(28); c.beginPath(); c.move(to: p(485, 734)); c.addLine(to: p(567, 734))
        c.addLine(to: p(594, 676)); c.addLine(to: p(637, 780)); c.addLine(to: p(670, 725))
        c.addCurve(to: p(708, 734), control1: p(682, 706), control2: p(690, 734))
        c.addLine(to: p(778, 734)); c.strokePath()
        // 막대그래프
        line(26, p(757, 561), p(757, 579)); line(26, p(798, 532), p(798, 579)); line(26, p(842, 512), p(842, 579))
        c.restoreGState()
    }

    /// 메뉴 막대용. 배경 밝기에 맞춰 macOS가 흰색이나 검은색으로 칠한다.
    static func menuBar(height: CGFloat = 18) -> NSImage {
        let size = NSSize(width: ceil(height * bounds.width / bounds.height), height: height)
        let i = NSImage(size: size, flipped: false) { r in
            draw(in: r, color: .black, NSGraphicsContext.current!.cgContext); return true
        }
        i.isTemplate = true
        return i
    }

    static func png(_ px: Int, _ body: (CGContext, CGFloat) -> Void) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        body(NSGraphicsContext(bitmapImageRep: rep)!.cgContext, CGFloat(px))
        return rep.representation(using: .png, properties: [:])!
    }
    /// 앱 아이콘용 iconset 폴더를 만든다. 빌드할 때만 쓴다.
    static func writeIconset(_ dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for pt in [16, 32, 128, 256, 512] { for s in [1, 2] {
            let d = png(pt * s) { c, n in
                let box = CGRect(x: 0, y: 0, width: n, height: n).insetBy(dx: n * 0.098, dy: n * 0.098)
                c.setFillColor(NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1).cgColor)
                c.addPath(CGPath(roundedRect: box, cornerWidth: n * 0.18, cornerHeight: n * 0.18, transform: nil))
                c.fillPath()
                draw(in: box.insetBy(dx: n * 0.1, dy: n * 0.1), color: .white, c)
            }
            try d.write(to: dir.appendingPathComponent("icon_\(pt)x\(pt)\(s == 2 ? "@2x" : "").png"))
        } }
    }
}
