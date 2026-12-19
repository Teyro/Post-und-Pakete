// App-Symbol: Vorlage ressourcen/symbol-1024.png (aus ressourcen/symbol.svg) – fürs iPhone randvoll ohne Alpha,
// für den Mac mit Rand, abgerundet und Schatten.
// Aufruf: swift scripts/symbol.swift <Ordner.iconset> <AppIcon-1024.png>
import AppKit
import ImageIO

let ordner = CommandLine.arguments[1]
let gross = CommandLine.arguments[2]
let vorlage = NSImage(contentsOfFile: "ressourcen/symbol-1024.png")!
try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)

/// rand: macOS-Symbole haben Luft drumherum, iOS-Symbole füllen die Fläche (iOS rundet selbst ab)
func bild(_ px: Int, mac: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let s = CGFloat(px)
    let rand = mac ? s * 0.1 : 0
    let flaeche = NSRect(x: rand, y: rand, width: s - 2 * rand, height: s - 2 * rand)
    let form = mac ? NSBezierPath(roundedRect: flaeche, xRadius: flaeche.width * 0.225, yRadius: flaeche.width * 0.225) : NSBezierPath(rect: flaeche)
    if mac {
        NSGraphicsContext.current?.saveGraphicsState()
        let schatten = NSShadow()
        schatten.shadowColor = NSColor.black.withAlphaComponent(0.3)
        schatten.shadowOffset = NSSize(width: 0, height: -s * 0.01)
        schatten.shadowBlurRadius = s * 0.025
        schatten.set()
        NSColor.black.setFill(); form.fill()
        NSGraphicsContext.current?.restoreGraphicsState()
    }
    form.addClip()
    vorlage.draw(in: flaeche)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (groesse, faktor) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = faktor == 1 ? "icon_\(groesse)x\(groesse).png" : "icon_\(groesse)x\(groesse)@2x.png"
    try! bild(groesse * faktor, mac: true).write(to: URL(fileURLWithPath: "\(ordner)/\(name)"))
}
// iOS will ein Symbol ohne Transparenz: auf eine Fläche ohne Alphakanal übertragen
// (direkt in ein RGB-Bild ohne Alpha zu zeichnen geht nicht – AppKit bekommt dafür keine Zeichenfläche, das Bild bliebe schwarz)
let rgba = NSBitmapImageRep(data: bild(1024, mac: false))!.cgImage!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.draw(rgba, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
let ohneAlpha = ctx.makeImage()!
let ziel = CGImageDestinationCreateWithURL(URL(fileURLWithPath: gross) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(ziel, ohneAlpha, nil)
precondition(CGImageDestinationFinalize(ziel), "Symbol konnte nicht geschrieben werden")
