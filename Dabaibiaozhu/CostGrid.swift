import UIKit

struct CostGrid {
    var cols: Int
    var rows: Int
    private var values: [CGFloat]

    init(cols: Int = 64, rows: Int = 48, values: [CGFloat]? = nil) {
        self.cols = cols
        self.rows = rows
        self.values = values ?? Array(repeating: 0, count: cols * rows)
    }

    func cost(col: CGFloat, row: CGFloat) -> CGFloat {
        guard cols > 0, rows > 0 else { return 0 }
        let c = Int(clamp(col.rounded(), 0, CGFloat(cols - 1)))
        let r = Int(clamp(row.rounded(), 0, CGFloat(rows - 1)))
        return values.indices.contains(r * cols + c) ? values[r * cols + c] : 0
    }

    func sample(nx: CGFloat, ny: CGFloat) -> CGFloat {
        cost(col: nx * CGFloat(cols - 1), row: ny * CGFloat(rows - 1))
    }

    static func empty(cols: Int = 64, rows: Int = 48) -> CostGrid {
        CostGrid(cols: cols, rows: rows)
    }

    static func build(from image: UIImage, imageSize: CGSize, margin: Margin, cols: Int = 72, rows: Int = 54) -> CostGrid {
        let content = contentSize(image: imageSize, margin: margin)
        guard content.width > 0, content.height > 0, cols > 4, rows > 4 else {
            return .empty(cols: cols, rows: rows)
        }

        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = true
        let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: cols, height: rows), format: rendererFormat).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: cols, height: rows))
            let drawRect = CGRect(
                x: margin.left / content.width * CGFloat(cols),
                y: margin.top / content.height * CGFloat(rows),
                width: imageSize.width / content.width * CGFloat(cols),
                height: imageSize.height / content.height * CGFloat(rows)
            )
            image.draw(in: drawRect)
        }

        guard let cgImage = thumbnail.cgImage else {
            return .empty(cols: cols, rows: rows)
        }

        var pixels = [UInt8](repeating: 255, count: cols * rows * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: cols,
                    height: rows,
                    bitsPerComponent: 8,
                    bytesPerRow: cols * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cols, height: rows))
        }

        var gray = Array(repeating: CGFloat(0), count: cols * rows)
        var saturation = Array(repeating: CGFloat(0), count: cols * rows)
        for index in 0..<(cols * rows) {
            let base = index * 4
            let r = CGFloat(pixels[base]) / 255
            let g = CGFloat(pixels[base + 1]) / 255
            let b = CGFloat(pixels[base + 2]) / 255
            let maxComponent = max(r, max(g, b))
            let minComponent = min(r, min(g, b))
            gray[index] = 0.299 * r + 0.587 * g + 0.114 * b
            saturation[index] = maxComponent == 0 ? 0 : (maxComponent - minComponent) / maxComponent
        }

        let imageX = margin.left / content.width * CGFloat(cols)
        let imageY = margin.top / content.height * CGFloat(rows)
        let imageWidth = imageSize.width / content.width * CGFloat(cols)
        let imageHeight = imageSize.height / content.height * CGFloat(rows)
        var raw = Array(repeating: CGFloat(0), count: cols * rows)

        for y in 1..<(rows - 1) {
            for x in 1..<(cols - 1) {
                let index = y * cols + x
                let gx =
                    -gray[index - cols - 1] - 2 * gray[index - 1] - gray[index + cols - 1] +
                    gray[index - cols + 1] + 2 * gray[index + 1] + gray[index + cols + 1]
                let gy =
                    -gray[index - cols - 1] - 2 * gray[index - cols] - gray[index - cols + 1] +
                    gray[index + cols - 1] + 2 * gray[index + cols] + gray[index + cols + 1]
                var variance: CGFloat = 0
                for yy in -1...1 {
                    for xx in -1...1 {
                        let delta = gray[index + yy * cols + xx] - gray[index]
                        variance += delta * delta
                    }
                }
                let nx = CGFloat(x) / CGFloat(cols - 1)
                let ny = CGFloat(y) / CGFloat(rows - 1)
                let center = 1 - clamp(hypot(nx - 0.5, ny - 0.5) / 0.72, 0, 1)
                raw[index] = hypot(gx, gy) * 0.62 + variance * 2.4 + saturation[index] * 0.18 + center * 0.1

                let insideImage =
                    CGFloat(x) >= imageX &&
                    CGFloat(x) <= imageX + imageWidth &&
                    CGFloat(y) >= imageY &&
                    CGFloat(y) <= imageY + imageHeight
                if !insideImage { raw[index] = 0 }
            }
        }

        var blurred = blurGrid(raw, cols: cols, rows: rows)
        let maxValue = blurred.max() ?? 0
        if maxValue > 0 {
            blurred = blurred.map { clamp($0 / maxValue, 0, 1) }
        }
        return CostGrid(cols: cols, rows: rows, values: blurred)
    }

    private static func blurGrid(_ values: [CGFloat], cols: Int, rows: Int) -> [CGFloat] {
        var output = Array(repeating: CGFloat(0), count: values.count)
        let weights: [[CGFloat]] = [
            [1, 2, 1],
            [2, 4, 2],
            [1, 2, 1]
        ]

        for y in 0..<rows {
            for x in 0..<cols {
                var sum: CGFloat = 0
                var weight: CGFloat = 0
                for yy in -1...1 {
                    for xx in -1...1 {
                        let sx = Int(clamp(CGFloat(x + xx), 0, CGFloat(cols - 1)))
                        let sy = Int(clamp(CGFloat(y + yy), 0, CGFloat(rows - 1)))
                        let w = weights[yy + 1][xx + 1]
                        sum += values[sy * cols + sx] * w
                        weight += w
                    }
                }
                output[y * cols + x] = sum / weight
            }
        }
        return output
    }
}
