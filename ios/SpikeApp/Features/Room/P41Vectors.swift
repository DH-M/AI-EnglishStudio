// Native vector paths precompiled from the approved P4.0 scene.js layout A
// and ui.js's Sam portrait (939d2fa). All drawing is local; no image decoder,
// web view, network, or screenshot is used. Coordinates are the shared art space.
import SwiftUI

enum P41Ink {
    static func color(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }
    static let paper = color(0xf9f7ef)
    static let ink = color(0x263a31)
    static let green = color(0x294c3e)
    static let brass = color(0x89633e)
    static let line = color(0xd8d4c7)
}

enum P41Vectors {
    struct Layer {
        let path: Path
        let fill, stroke: Color?
        let width: CGFloat
        let rounded: Bool
        let opacity: Double
        let clip: CGRect?
        let wall: Bool
        init(_ path: Path, fill: UInt32? = nil, stroke: UInt32? = nil, width: CGFloat = 1, rounded: Bool = false, opacity: Double = 1, clip: CGRect? = nil, wall: Bool = false) {
            self.path = path; self.fill = fill.map(P41Ink.color); self.stroke = stroke.map(P41Ink.color)
            self.width = width; self.rounded = rounded; self.opacity = opacity; self.clip = clip; self.wall = wall
        }
    }
    static func draw(_ layers: [Layer], context: GraphicsContext) {
        for l in layers {
            var c = context
            if let clip = l.clip { c.clip(to: Path(clip)) }
            c.opacity *= l.opacity
            if l.wall {
                c.fill(l.path, with: .linearGradient(Gradient(colors: [P41Ink.color(0xf2e7d1), P41Ink.color(0xdfd3bd)]),
                      startPoint: .init(x: -15, y: -210), endPoint: .init(x: 384, y: 320)))
            } else if let fill = l.fill {
                c.fill(l.path, with: .color(fill))
            }
            if let stroke = l.stroke {
                c.stroke(l.path, with: .color(stroke), style: StrokeStyle(lineWidth: l.width, lineCap: l.rounded ? .round : .butt))
            }
        }
    }
    private static func grain() -> [Layer] {
        var dark = Path(), light = Path()
        for row in -14...43 {
            for col in -1...31 {
                let x = CGFloat(col * 13), y = CGFloat(row * 15)
                dark.addEllipse(in: .init(x: x + 1.45, y: y + 4.45, width: 1.1, height: 1.1))
                light.addEllipse(in: .init(x: x + 10.45, y: y + 10.45, width: 1.1, height: 1.1))
            }
        }
        return [Layer(dark, fill: 0x745d46, opacity: 0.11), Layer(light, fill: 0xffffff, opacity: 0.19)]
    }

    // Source-order boundaries are captured while constructing the original drawing:
    // background/chair/desk, six book paths (including its contact shadow), cup/foreground/grain.
    static let roomLayers: (back: [Layer], book: [Layer], front: [Layer]) = {
        var result: [Layer] = []
        result.append(Layer(Path(CGRect(x: -15, y: -210, width: 420, height: 530)), wall: true))
        result.append(Layer(Path(CGRect(x: -15, y: 320, width: 420, height: 330)), fill: 0xa27c62))
        result.append(Layer(Path(CGRect(x: 0, y: 316, width: 390, height: 6)), fill: 0xb69b7d))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -50, y: 321))
            q.addLine(to: .init(x: -260, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 35, y: 321))
            q.addLine(to: .init(x: -103, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 120, y: 321))
            q.addLine(to: .init(x: 54, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 205, y: 321))
            q.addLine(to: .init(x: 211, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 290, y: 321))
            q.addLine(to: .init(x: 368, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 375, y: 321))
            q.addLine(to: .init(x: 525, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 460, y: 321))
            q.addLine(to: .init(x: 682, y: 620))
        }, stroke: 0x70563d, width: 0.8))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 0, y: 356))
            q.addLine(to: .init(x: 390, y: 356))
        }, stroke: 0x79644d, width: 0.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 0, y: 396))
            q.addLine(to: .init(x: 390, y: 396))
        }, stroke: 0x79644d, width: 0.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 0, y: 452))
            q.addLine(to: .init(x: 390, y: 452))
        }, stroke: 0x79644d, width: 0.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 0, y: 526))
            q.addLine(to: .init(x: 390, y: 526))
        }, stroke: 0x79644d, width: 0.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -10, y: 342))
            q.addLine(to: .init(x: 222, y: 329))
            q.addLine(to: .init(x: 279, y: 380))
            q.addLine(to: .init(x: 4, y: 400))
            q.closeSubpath()
        }, fill: 0xc2b29a, opacity: 0.78))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -7, y: 350))
            q.addLine(to: .init(x: 224, y: 336))
            q.move(to: .init(x: 17, y: 392))
            q.addLine(to: .init(x: 266, y: 375))
        }, fill: 0x000000, stroke: 0xede0c5, width: 2, opacity: 0.55))
        result.append(Layer(Path(CGRect(x: 10, y: 9, width: 174, height: 208)), fill: 0xac9980))
        result.append(Layer(Path(CGRect(x: 13, y: 11, width: 168, height: 202)), fill: 0xf0dbc1))
        result.append(Layer(Path(CGRect(x: 18, y: 17, width: 158, height: 190)), fill: 0xc3d1c3, clip: CGRect(x: 18, y: 17, width: 158, height: 190)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 18, y: 122))
            q.addQuadCurve(to: .init(x: 82.188, y: 103), control: .init(x: 53.55, y: 69))
            q.addQuadCurve(to: .init(x: 176, y: 63), control: .init(x: 110.825, y: 137))
            q.addLine(to: .init(x: 176, y: 207))
            q.addLine(to: .init(x: 18, y: 207))
            q.closeSubpath()
        }, fill: 0xa4baa8, clip: CGRect(x: 18, y: 17, width: 158, height: 190)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 8.125, y: 147))
            q.addQuadCurve(to: .init(x: 88.112, y: 135), control: .init(x: 65.4, y: 110))
            q.addQuadCurve(to: .init(x: 179.95, y: 103), control: .init(x: 110.825, y: 160))
            q.addLine(to: .init(x: 179.95, y: 207))
            q.addLine(to: .init(x: 8.125, y: 207))
            q.closeSubpath()
        }, fill: 0x7f9a86, clip: CGRect(x: 18, y: 17, width: 158, height: 190)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 27.875, y: 207))
            q.addQuadCurve(to: .init(x: 71.325, y: 113), control: .init(x: 51.575, y: 148))
            q.move(to: .init(x: 52.563, y: 163))
            q.addLine(to: .init(x: 34.788, y: 144))
            q.move(to: .init(x: 59.475, y: 141))
            q.addLine(to: .init(x: 82.188, y: 132))
            q.move(to: .init(x: 133.538, y: 207))
            q.addQuadCurve(to: .init(x: 141.438, y: 112), control: .init(x: 125.638, y: 146))
            q.move(to: .init(x: 128.6, y: 166))
            q.addLine(to: .init(x: 109.838, y: 154))
        }, stroke: 0x78917a, width: 1.987, clip: CGRect(x: 18, y: 17, width: 158, height: 190)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 3.188, y: 61))
            q.addQuadCurve(to: .init(x: 70.338, y: 50), control: .init(x: 41.7, y: 84))
            q.move(to: .init(x: 60.462, y: 62))
            q.addLine(to: .init(x: 58.488, y: 50))
            q.move(to: .init(x: 50.587, y: 66))
            q.addLine(to: .init(x: 41.7, y: 63))
        }, stroke: 0x91a58b, width: 1.987, clip: CGRect(x: 18, y: 17, width: 158, height: 190)))
        result.append(Layer(Path(CGRect(x: 93.84, y: 17, width: 5, height: 190)), fill: 0xebe0c9))
        result.append(Layer(Path(CGRect(x: 18, y: 112, width: 158, height: 5)), fill: 0xe8d9bc))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 8, y: 208))
            q.addLine(to: .init(x: 186, y: 208))
            q.addLine(to: .init(x: 190, y: 214))
            q.addLine(to: .init(x: 4, y: 214))
            q.closeSubpath()
        }, fill: 0xc4aa86))
        result.append(Layer(Path(CGRect(x: 5, y: 214, width: 184, height: 4)), fill: 0x90765e))
        result.append(Layer(Path(CGRect(x: 266, y: 48, width: 51, height: 65)), fill: 0x756651, opacity: 0.25))
        result.append(Layer(Path(CGRect(x: 263, y: 45, width: 51, height: 65)), fill: 0x8a6a50))
        result.append(Layer(Path(CGRect(x: 266, y: 48, width: 45, height: 59)), fill: 0xeee0c6))
        result.append(Layer(Path(CGRect(x: 272, y: 54, width: 33, height: 47)), fill: 0xddbd9c, clip: CGRect(x: 272, y: 54, width: 33, height: 47)))
        result.append(Layer(Path(ellipseIn: CGRect(x: 287.675, y: 60.208, width: 13.2, height: 14.189)), fill: 0xb76f50, clip: CGRect(x: 272, y: 54, width: 33, height: 47)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 269.525, y: 100.113))
            q.addLine(to: .init(x: 269.525, y: 89.472))
            q.addQuadCurve(to: .init(x: 287.675, y: 82.377), control: .init(x: 276.125, y: 66.415))
            q.addQuadCurve(to: .init(x: 306.65, y: 74.396), control: .init(x: 299.225, y: 98.34))
            q.addLine(to: .init(x: 306.65, y: 101.887))
        }, fill: 0x6f816c, clip: CGRect(x: 272, y: 54, width: 33, height: 47)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 272, y: 99.226))
            q.addQuadCurve(to: .init(x: 307.475, y: 91.245), control: .init(x: 285.2, y: 80.604))
            q.addLine(to: .init(x: 307.475, y: 101.887))
        }, fill: 0x435950, clip: CGRect(x: 272, y: 54, width: 33, height: 47)))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 18, y: 217))
            q.addLine(to: .init(x: 176, y: 217))
            q.addLine(to: .init(x: 284, y: 334))
            q.addLine(to: .init(x: 78, y: 351))
            q.closeSubpath()
        }, fill: 0xfff5cf, opacity: 0.3))
        result.append(Layer(Path(ellipseIn: CGRect(x: 277, y: 353, width: 78, height: 14)), fill: 0x40352d, opacity: 0.13))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 293, y: 284))
            q.addLine(to: .init(x: 287, y: 356))
            q.move(to: .init(x: 336, y: 284))
            q.addLine(to: .init(x: 344, y: 355))
            q.move(to: .init(x: 289, y: 219))
            q.addLine(to: .init(x: 295, y: 296))
            q.move(to: .init(x: 341, y: 219))
            q.addLine(to: .init(x: 336, y: 294))
        }, fill: 0x000000, stroke: 0x654e3a, width: 6, rounded: true))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 291, y: 215))
            q.addQuadCurve(to: .init(x: 341, y: 216), control: .init(x: 318, y: 210))
            q.addLine(to: .init(x: 339, y: 243))
            q.addQuadCurve(to: .init(x: 292, y: 244), control: .init(x: 315, y: 238))
            q.closeSubpath()
        }, fill: 0xaa7952, stroke: 0x7f6048, width: 2, rounded: true))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 295, y: 221))
            q.addQuadCurve(to: .init(x: 335, y: 221), control: .init(x: 315, y: 218))
            q.move(to: .init(x: 298, y: 228))
            q.addQuadCurve(to: .init(x: 331, y: 227), control: .init(x: 314, y: 226))
        }, fill: 0x000000, stroke: 0xc9a077, width: 1, rounded: true))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 292, y: 277))
            q.addQuadCurve(to: .init(x: 341, y: 277), control: .init(x: 315, y: 273))
            q.addLine(to: .init(x: 349, y: 289))
            q.addQuadCurve(to: .init(x: 284, y: 289), control: .init(x: 317, y: 298))
            q.closeSubpath()
        }, fill: 0xb7926b, stroke: 0x775c43, width: 2, rounded: true))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 285, y: 290))
            q.addQuadCurve(to: .init(x: 348, y: 290), control: .init(x: 315, y: 297))
        }, fill: 0x000000, stroke: 0x73563f, width: 4, rounded: true))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 40, y: 254))
            q.addLine(to: .init(x: 246, y: 254))
            q.addLine(to: .init(x: 258, y: 324))
            q.addLine(to: .init(x: 275, y: 338))
            q.addLine(to: .init(x: 72, y: 333))
            q.closeSubpath()
        }, fill: 0x574035, opacity: 0.09))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 47, y: 259))
            q.addLine(to: .init(x: 55, y: 259))
            q.addLine(to: .init(x: 50, y: 353))
            q.addLine(to: .init(x: 44, y: 353))
            q.closeSubpath()
            q.move(to: .init(x: 233, y: 259))
            q.addLine(to: .init(x: 241, y: 259))
            q.addLine(to: .init(x: 249, y: 353))
            q.addLine(to: .init(x: 243, y: 353))
            q.closeSubpath()
        }, fill: 0x80563e))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 65, y: 253))
            q.addLine(to: .init(x: 70, y: 253))
            q.addLine(to: .init(x: 72, y: 331))
            q.addLine(to: .init(x: 67, y: 331))
            q.closeSubpath()
            q.move(to: .init(x: 220, y: 255))
            q.addLine(to: .init(x: 225, y: 255))
            q.addLine(to: .init(x: 228, y: 335))
            q.addLine(to: .init(x: 222, y: 335))
            q.closeSubpath()
        }, fill: 0x8d674b))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 33, y: 253))
            q.addLine(to: .init(x: 46, y: 246))
            q.addLine(to: .init(x: 244, y: 246))
            q.addLine(to: .init(x: 254, y: 253))
            q.addLine(to: .init(x: 254, y: 260))
            q.addLine(to: .init(x: 33, y: 260))
            q.closeSubpath()
        }, fill: 0xab6e48, stroke: 0x715441, width: 1.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 35, y: 253))
            q.addLine(to: .init(x: 252, y: 253))
        }, fill: 0x000000, stroke: 0xd0a17b, width: 2))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 143.5, y: 262))
            q.addLine(to: .init(x: 234.11, y: 262))
            q.addLine(to: .init(x: 234.11, y: 279))
            q.addLine(to: .init(x: 143.5, y: 279))
            q.closeSubpath()
        }, fill: 0xa67c58))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 176.65, y: 270))
            q.addLine(to: .init(x: 192.65, y: 270))
        }, fill: 0x000000, stroke: 0x795a43, width: 2, rounded: true))
        let bookStart = result.count
        result.append(Layer(Path(ellipseIn: CGRect(x: 277, y: 282, width: 64, height: 8)), fill: 0x473927, opacity: 0.18))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 284, y: 273))
            q.addLine(to: .init(x: 318, y: 265))
            q.addLine(to: .init(x: 336, y: 279))
            q.addLine(to: .init(x: 301, y: 289))
            q.closeSubpath()
        }, fill: 0x345367))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 284, y: 272))
            q.addLine(to: .init(x: 316, y: 265))
            q.addLine(to: .init(x: 334, y: 276))
            q.addLine(to: .init(x: 334, y: 280))
            q.addLine(to: .init(x: 302, y: 287))
            q.addLine(to: .init(x: 284, y: 278))
            q.closeSubpath()
        }, fill: 0xd3c9aa, stroke: 0x547184, width: 1))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 282, y: 270))
            q.addLine(to: .init(x: 316, y: 262))
            q.addLine(to: .init(x: 336, y: 276))
            q.addLine(to: .init(x: 301, y: 285))
            q.closeSubpath()
        }, fill: 0x537b91, stroke: 0x36556b, width: 1))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 287, y: 269))
            q.addLine(to: .init(x: 306, y: 283))
            q.move(to: .init(x: 303, y: 270))
            q.addLine(to: .init(x: 317, y: 267))
            q.move(to: .init(x: 307, y: 273))
            q.addLine(to: .init(x: 319, y: 270))
        }, stroke: 0xa4b5ae, width: 1.3))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 322, y: 281))
            q.addLine(to: .init(x: 327, y: 280))
            q.addLine(to: .init(x: 329, y: 288))
            q.addLine(to: .init(x: 325, y: 286))
            q.addLine(to: .init(x: 323, y: 288))
            q.closeSubpath()
        }, fill: 0xa85d47))
        let bookEnd = result.count
        result.append(Layer(Path(ellipseIn: CGRect(x: 83, y: 245.2, width: 44, height: 7.6)), fill: 0x473927, opacity: 0.19))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 114, y: 224))
            q.addCurve(to: .init(x: 115, y: 241), control1: .init(x: 132, y: 219), control2: .init(x: 132, y: 240))
        }, stroke: 0xad7d26, width: 6))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 114, y: 223))
            q.addCurve(to: .init(x: 117, y: 238), control1: .init(x: 129, y: 219), control2: .init(x: 129, y: 236))
        }, stroke: 0xf3ce77, width: 3))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 88, y: 219))
            q.addQuadCurve(to: .init(x: 118, y: 220), control: .init(x: 102, y: 214))
            q.addLine(to: .init(x: 115, y: 243))
            q.addQuadCurve(to: .init(x: 103, y: 249), control: .init(x: 114, y: 249))
            q.addQuadCurve(to: .init(x: 90, y: 243), control: .init(x: 92, y: 249))
            q.closeSubpath()
        }, fill: 0xdfae42, stroke: 0xad7d26, width: 1.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 93, y: 223))
            q.addLine(to: .init(x: 95, y: 240))
        }, fill: 0x000000, stroke: 0xf3ce77, width: 4, rounded: true))
        result.append(Layer(Path(ellipseIn: CGRect(x: 89, y: 216.5, width: 28, height: 7)), fill: 0xad7d26, stroke: 0xf3ce77, width: 2))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 94, y: 220))
            q.addQuadCurve(to: .init(x: 111, y: 220), control: .init(x: 102, y: 218))
        }, stroke: 0x594836, width: 1, opacity: 0.5))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -23, y: 358))
            q.addLine(to: .init(x: 22, y: 349))
            q.addLine(to: .init(x: 64, y: 378))
            q.addLine(to: .init(x: 64, y: 420))
            q.addLine(to: .init(x: -23, y: 420))
            q.closeSubpath()
        }, fill: 0xbda383))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -18, y: 351))
            q.addLine(to: .init(x: 19, y: 344))
            q.addLine(to: .init(x: 65, y: 371))
            q.addLine(to: .init(x: 61, y: 381))
            q.addLine(to: .init(x: -18, y: 369))
            q.closeSubpath()
        }, fill: 0xecddc6))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -14, y: 366))
            q.addLine(to: .init(x: 26, y: 357))
            q.addLine(to: .init(x: 64, y: 380))
            q.addLine(to: .init(x: 61, y: 412))
            q.addLine(to: .init(x: -14, y: 397))
            q.closeSubpath()
        }, fill: 0xafa487))
        result.append(Layer(Path { q in
            q.move(to: .init(x: -12, y: 369))
            q.addLine(to: .init(x: 29, y: 361))
            q.move(to: .init(x: 1, y: 380))
            q.addLine(to: .init(x: 30, y: 374))
        }, stroke: 0xdaceb5, width: 2))
        result.append(contentsOf: grain())
        return (Array(result[..<bookStart]), Array(result[bookStart..<bookEnd]), Array(result[bookEnd...]))
    }()

    static let room = roomLayers.back + roomLayers.book + roomLayers.front

    static let avatar: [Layer] = {
        var result: [Layer] = []
        result.append(Layer(Path(CGRect(x: 0, y: 0, width: 40, height: 40)), fill: 0xc9d4b7))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 3, y: 43))
            q.addQuadCurve(to: .init(x: 15, y: 28), control: .init(x: 4, y: 29))
            q.addLine(to: .init(x: 25, y: 28))
            q.addQuadCurve(to: .init(x: 38, y: 43), control: .init(x: 35, y: 29))
        }, fill: 0x3f5b52))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 16, y: 26))
            q.addLine(to: .init(x: 16, y: 30))
            q.addQuadCurve(to: .init(x: 24, y: 30), control: .init(x: 20, y: 35))
            q.addLine(to: .init(x: 24, y: 24))
        }, fill: 0xb37a58))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 10, y: 16))
            q.addQuadCurve(to: .init(x: 22, y: 5), control: .init(x: 10, y: 4))
            q.addQuadCurve(to: .init(x: 30, y: 21), control: .init(x: 33, y: 6))
            q.addQuadCurve(to: .init(x: 20, y: 30), control: .init(x: 29, y: 30))
            q.addQuadCurve(to: .init(x: 10, y: 16), control: .init(x: 11, y: 29))
        }, fill: 0xcf9872))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 9, y: 19))
            q.addQuadCurve(to: .init(x: 17, y: 3), control: .init(x: 3, y: 5))
            q.addQuadCurve(to: .init(x: 30, y: 6), control: .init(x: 24, y: 0))
            q.addQuadCurve(to: .init(x: 31, y: 18), control: .init(x: 35, y: 11))
            q.addLine(to: .init(x: 28, y: 15))
            q.addLine(to: .init(x: 27, y: 10))
            q.addQuadCurve(to: .init(x: 13, y: 14), control: .init(x: 21, y: 16))
            q.addLine(to: .init(x: 12, y: 20))
            q.closeSubpath()
        }, fill: 0x493e31))
        result.append(Layer(Path { q in
            q.move(to: .init(x: 16, y: 20))
            q.addLine(to: .init(x: 16.3, y: 20))
            q.move(to: .init(x: 24.3, y: 20))
            q.addLine(to: .init(x: 24.6, y: 20))
            q.move(to: .init(x: 17.6, y: 25))
            q.addQuadCurve(to: .init(x: 22.6, y: 24), control: .init(x: 20.6, y: 26))
        }, stroke: 0x513a2f, width: 1.4, rounded: true))
        return result
    }()
}
