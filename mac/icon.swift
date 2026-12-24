// Draws the app icon. Built with HopMark.swift by build.sh: icon <folder.iconset>
import AppKit

@main enum Icon {
    static func main() throws {
        let folder = URL(filePath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (points, scale) in [16, 32, 128, 256, 512].flatMap({ [($0, 1), ($0, 2)] }) {
            let size = CGFloat(points * scale)
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            // Apple's grid: an 824 point tile in a 1024 point square
            let tile = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * 100 / 1024, dy: size * 100 / 1024)
            NSGradient(starting: NSColor(red: 0.22, green: 0.60, blue: 1, alpha: 1),
                       ending: NSColor(red: 0.02, green: 0.42, blue: 0.96, alpha: 1))!
                .draw(in: NSBezierPath(roundedRect: tile, xRadius: size * 185 / 1024, yRadius: size * 185 / 1024), angle: -90)
            let mark = size * 0.54
            HopMark.image(size: mark, color: .white).draw(
                in: NSRect(x: (size - mark) / 2, y: (size - mark) / 2 + size * 0.012, width: mark, height: mark))
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
        }
    }
}
