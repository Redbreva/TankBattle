import Foundation

/// Software RGBA framebuffer for crisp nearest-neighbour 1984 BBC Micro rendering.
public struct PixelBuffer: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt32]  // 0xAABBGGRR (little-endian RGBA8)

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.pixels = [UInt32](repeating: 0xFF00_0000, count: width * height)
    }

    @inline(__always)
    public static func rgba(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) -> UInt32 {
        UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)
    }

    public mutating func clear(_ color: UInt32 = 0xFF00_0000) {
        pixels.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            base.initialize(repeating: color, count: width * height)
        }
    }

    @inline(__always)
    public mutating func setPixel(_ x: Int, _ y: Int, _ color: UInt32) {
        guard x >= 0, x < width, y >= 0, y < height else { return }
        pixels[y * width + x] = color
    }

    public mutating func fillRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt32) {
        let x0 = max(0, x)
        let y0 = max(0, y)
        let x1 = min(width, x + w)
        let y1 = min(height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        for py in y0..<y1 {
            let row = py * width
            for px in x0..<x1 {
                pixels[row + px] = color
            }
        }
    }

    /// Classic Bresenham integer line draw (crisp 1px BBC vector aesthetic).
    public mutating func line(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ color: UInt32) {
        var cx = x0
        var cy = y0
        let dx = abs(x1 - x0)
        let dy = -abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1
        let sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        var steps = 0
        let maxSteps = width + height + 16
        while steps < maxSteps {
            setPixel(cx, cy, color)
            if cx == x1 && cy == y1 { break }
            let e2 = err * 2
            if e2 >= dy { err += dy; cx += sx }
            if e2 <= dx { err += dx; cy += sy }
            steps += 1
        }
    }

    public mutating func circleOutline(cx: Int, cy: Int, r: Int, color: UInt32) {
        var x = r
        var y = 0
        var d = 1 - r
        while x >= y {
            setPixel(cx + x, cy + y, color)
            setPixel(cx + y, cy + x, color)
            setPixel(cx - y, cy + x, color)
            setPixel(cx - x, cy + y, color)
            setPixel(cx - x, cy - y, color)
            setPixel(cx - y, cy - x, color)
            setPixel(cx + y, cy - x, color)
            setPixel(cx + x, cy - y, color)
            y += 1
            if d < 0 {
                d += 2 * y + 1
            } else {
                x -= 1
                d += 2 * (y - x) + 1
            }
        }
    }
}
