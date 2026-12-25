import CoreGraphics

/// The original 33 × 28 sprite, with room for the stride and ground shadow.
struct Kitten {
    static let size = CGSize(width: 24, height: 22)
    static func frameCount(_ lamp: Lamp) -> Int { lamp == .pending ? 24 : 8 }
    private let pen: CGContext

    private static let colors: [Character: CGColor] = [
        "#": 0x4A3320, "o": 0xF6C290, "s": 0xBF875A, "w": 0xFDFBF7,
        "e": 0x5F4C42, "p": 0xF8D2BE, "n": 0xD19CA7, "a": 0xBFBBB4,
        "1": 0xBEBEBE, "2": 0xAFAFAF, "3": 0xA5A5A5, "4": 0x959595
    ].mapValues { rgb in
        CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    static func draw(in context: CGContext, lamp: Lamp, phase: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: 1.5, y: 20)
        context.scaleBy(x: 0.5, y: -0.5)
        context.setShouldAntialias(false)
        let cat = Kitten(pen: context)
        let turn = phase / (2 * .pi)
        let time = turn - floor(turn)
        cat.stamp(["122234444444444432221", "..12222333333322221"], 5, 28)
        let count = frameCount(lamp)
        let step = Int(time * CGFloat(count) + 1e-7) % count
        if lamp == .pending { cat.sit(step) }
        else { cat.stride(step, running: lamp == .working) }
    }

    private func stamp(_ rows: [String], _ x: Int, _ y: Int, bend: Int = 0, offsetY: Int = 0) {
        // Four source cells span five Retina pixels. Snap cell boundaries once
        // on a shared grid so adjoining pieces meet without gaps or overlap.
        func pixel(_ cell: Int) -> Int { (cell * 5 + 2) / 4 }
        for (line, row) in rows.enumerated() {
            let shift = bend * (rows.count - line - 1) / max(1, rows.count - 1)
            let top = pixel(y + line) + offsetY
            let height = pixel(y + line + 1) - pixel(y + line)
            for (column, symbol) in row.enumerated() where symbol != "." {
                guard let color = Self.colors[symbol] else {
                    assertionFailure("Unknown sprite color")
                    continue
                }
                pen.setFillColor(color)
                let left = pixel(x + column)
                pen.fill(CGRect(x: left + shift, y: top,
                                width: pixel(x + column + 1) - left, height: height))
            }
        }
    }

    // The eyes are two one-cell columns. Keep the white blaze off-center,
    // the nose one cell wide, and the stripes on the forehead in all poses.
    private static let head = [
        "...###",
        "...#wo##",
        "...#woss#######",
        "...#ossossoooo#",
        "..#osososoooww#",
        "..#osososooow#",
        ".#ooowsoooooo#",
        ".#oowwooooooo#",
        "##oewwweoooo###",
        ".#pewwwepoooo",
        "##wwnwwwwwoo##",
        ".#wwwwwwwoooo",
        "..#wwwwwoooo",
        "...####os###"
    ]

    private static let tail = [
        ".....###",
        "....#sss#",
        "...#ooss#",
        "..#soo##",
        "..#ss#",
        ".#os#",
        ".#oo#",
        "#sso#",
        "#ss#",
        "#os#",
        "#oo#",
        ".#o#",
        ".#o#"
    ]

    private static let torso = [
        ".....#####",
        "...##sssss##",
        "..#ssssoosso#",
        "....sosooosoo#",
        "....oosooosooo#",
        "....oosooosooo#",
        "...ooosoooooooo#",
        "...oooooooooooo#",
        "...ooooooooooos#",
        "....ooooooossso#",
        "..ooooo#ooooooo#",
        "...oooo#ssoooo#",
        "..oooow",
        ".ooooww",
        ".oooowa"
    ]

    // Forepaws start below the chin, hind paws at the striped haunch.
    // The first pose is the reference stride, also used with Reduce Motion.
    private struct Gait {
        let rise: Int
        let swing: Int
        let front: [String]
        let back: [String]
        init(_ rise: Int, _ swing: Int, _ front: [String], _ back: [String]) {
            self.rise = rise
            self.swing = swing
            self.front = front
            self.back = back
        }
    }

    private static let run = [
        Gait(0, 0,
             ["....#ooos#oosss###", ".....#oss#oooo#", "......#ooo#os#", ".......#oo#oow#", "........##.#oo#", "............##"],
             ["#oooooo#", "a##ooss#", "#oo#oo#", "#wwooo#", ".#wwo#", "..###"]),
        Gait(0, -1,
             ["....#ooss#oosss###", ".....#ooo#oooo#", "......#oo#sso#", ".......#oo#ooo#", "........##.#woo#", "............###"],
             ["#oooooo#", "a##ooss#", "#oo#ooo#", ".#wsooo#", "..#wooo#", "...#woo#", "....#ww#", ".....##"]),
        Gait(1, -2,
             ["....#oss#oosss####", "...#ooo#oooo#", "...#ww#osso#", "....##ooo#", ".....#woo#", "......###"],
             ["#oooooo#", "a##ooss#", "#oo#ooo#", ".#w#osso#", "..##oooo#", ".....#ooo#", "......#ww#", ".......##"]),
        Gait(2, -1,
             ["...#ossoosss######", "..#oo#oooo#", ".#oo#osso#", "#ww#ooo#", ".##woo#", "...###"],
             ["#oooooo#", "a##ooss#", "#oo#oooo#", ".#ww#ssoo#", "..##.#oooo#", "......##oww#", "........###"]),
        Gait(1, 1,
             ["...#oss#oosss#####", "..#ooo#oooo#", "..#so#osso#", ".#oo#ooo#", ".#w#ooo#", "..##wo#", "...#ww#", "....##"],
             ["#oooooo#", "a##ooss#", "#oo#ooo#", ".#ww#sooo#", "..##.#oww#", "......###"]),
        Gait(0, 2,
             ["....#oss#ooss#####", "...#ooo#oooo#", "...#oo#osso#", "...#wo#ooo#", "....###woo#", ".......###"],
             ["#oooooo#", "a##ooss#", "#oo#ooo#", "#ww#oow#", ".##.###"]),
        Gait(0, 1,
             ["....#ooss#oosss###", "....#ooo#oooo#", "....#soo#sso#", ".....#wo#oo#", "......###wo#", ".........##"],
             ["#oooooo#", "a#oosss#", "#oo#ooo#", "#wwooo#", ".#ww##", "..##"]),
        Gait(1, 0,
             ["....#ooos#oosss###", ".....#oss#oooo#", "......#oo#sso#", ".......##ooow#", ".........####"],
             ["#oooooo#", "a#oosss#", "#oo#ooo#", "#wwsoo#", ".#wwo#", "..###"])
    ]

    private func stride(_ step: Int, running: Bool) {
        let pose = (running ? Self.run : Self.walk)[step]
        // Move by whole output pixels to keep the face steady throughout a jump.
        pen.translateBy(x: 0, y: -CGFloat(pose.rise))
        stamp(Self.tail, 24, 0, bend: pose.swing)
        stamp(Self.torso, 11, 7)
        stamp(pose.front, 1, 22)
        stamp(pose.back, 18, 19)
        stamp(Self.head, 0, 8)
    }

    private static let walk = [
        Gait(0, 0,
             ["....#ooss#oosss###", "...#ooo#oooo#", "...#so#osso#", "..#oo#.#ooo#", "..#ww#..#ww#", "...##....##"],
             ["#oooooo#", "a#oooss#", "#ooo#oo#", "#oss#so#", "#ooo#oo#", ".#oo#oo#", ".#ww#ww#", "..##.##"]),
        Gait(0, 1,
             ["....#ooss#oosss###", "....#oo#oooo#", "...#oo#osso#", "...#so#ooo#", "...#ww#wo#", "....##.##"],
             ["#oooooo#", "a#oooss#", "#oooo#o#", "#osso#o#", ".#ooo#so#", "..#oo#ww#", "..#ww###", "...##"]),
        Gait(1, 2,
             ["....#ooss#oosss###", "....#ooo#ooo#", "....#os#osso#", "....#oo#ooo#", "....#wo#ww#", ".....#wo##", "......##"],
             ["#oooooo#", "a#oooss#", "#oooo#o#", ".#sso#o#", "..#oo#oo#", "...#oo###", "....#oo#", "....#ww#", ".....##"]),
        Gait(0, 2,
             ["....#ooss#oosss###", "....#oooo#oo#", "...#ss#osso#", "...#ww#ooo#", "....##.#woo#", "........###"],
             ["#oooooo#", "a#oooss#", "#oooooo#", "#oss#oo#", "#ww#.#oo#", ".##..#so#", "......#ww#", ".......##"]),
        Gait(0, 1,
             ["....#ooss#oosss###", "...#ooo#oooo#", "...#so#osso#", "..#oo#.#ooo#", "..#ww#..#ww#", "...##....##"],
             ["#oooooo#", "a#oooss#", "#oooooo#", "#oss#oo#", "#oo#.#so#", "#oo#..#oo#", "#ww#..#ww#", ".##....##"]),
        Gait(0, 0,
             ["....#ooss#oosss###", "...#oooo#ooo#", "...#oso#.##ss#", "...#oo#...#ww#", "...#ww#....##", "....##"],
             ["#oooooo#", "a#oooss#", "#oo#ooo#", "#so#oso#", "#oo#.#oo#", ".#oo#.##", ".#ww#", "..##"]),
        Gait(1, -1,
             ["....#ooss#oosss###", "....#ooo#ooo#", "....#sso#ss#", "....#ooo#wo#", "....#ooo###", ".....#ww#", "......##"],
             ["#oooooo#", "a#oooss#", "#ooo#oo#", ".#sso#o#", "..#oo#s#", "..#oo#ww#", "..#oo###", "..#ww#", "...##"]),
        Gait(0, -1,
             ["....#ooss#oosss###", "....#ooo#ooo#", "...#oso#osso#", "...#ww#.#ooo#", "....##..#ww#", ".........##"],
             ["#oooooo#", "a#oooss#", "#oooooo#", ".#oso#oo#", "..#ww#so#", "...##.#oo#", "......#ww#", ".......##"])
    ]

    private func sit(_ step: Int) {
        let raised = step < 5 || step > 18
        let angle = CGFloat(step) * .pi / 12
        let bend = Int((2 * sin(angle)).rounded())
        // The tail curls behind the folded back leg.
        stamp([
            ".......###",
            "......#sss#",
            "......#soo#",
            ".....#oos#",
            "...##oss#",
            "###osso#",
            "ossoo##",
            "#####"
        ], 19, 20, bend: bend)
        stamp([
            ".....######",
            "....#ossoos#",
            "...#ooooosso#",
            "..#wwooooosso#",
            "..#wwwooooooo#",
            ".#owwwwoooooos#",
            ".#owwww#ooosso#",
            ".#owwws#ooooooo#",
            ".#owwso#oossooo#",
            ".#owwoo#oosssoo#",
            ".#owwoo#ooooooo#",
            ".#owwoo#oooooo#",
            "#www#ww#wwwooo#",
            "#ww#www#wwwwo#",
            ".############"
        ], 8, 13)
        stamp(Self.head, 4, 4, offsetY: raised ? 0 : 1)
        if raised {
            stamp([".###", "#www#", "#wwwo#", ".#ssso#", "..#ooo#", "...###"], 5, 18)
        }
        // A gold edge keeps the question mark legible on dark menu bars.
        stamp([
            "...oooo",
            "..o####o",
            ".o######o",
            "o##oooo##o",
            "o##o..o##o",
            ".oo..o###o",
            "....o###o",
            "...o###o",
            "...o##o",
            "....oo",
            "",
            "....oo",
            "...o##o",
            "...o##o",
            "....oo"
        ], 23, 2, offsetY: Int(cos(angle).rounded()))
    }
}
