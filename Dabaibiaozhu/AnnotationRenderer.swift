import SwiftUI
import UIKit

enum AnnotationRenderer {
    static func render(document: AnnotationDocument, grid: CostGrid) -> UIImage? {
        guard let image = document.sourceImage, document.imageNaturalSize.width > 0, document.imageNaturalSize.height > 0 else {
            return nil
        }

        let exportSize = contentSize(image: document.imageNaturalSize, margin: document.margin)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        return UIGraphicsImageRenderer(size: exportSize, format: format).image { rendererContext in
            let context = rendererContext.cgContext
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: exportSize))
            image.draw(in: CGRect(x: document.margin.left, y: document.margin.top, width: document.imageNaturalSize.width, height: document.imageNaturalSize.height))

            for mark in document.circleMarks {
                drawCircleMark(context: context, mark: mark, size: exportSize, style: document.style)
            }

            let layout = AnnotationLayout.layoutAnnotations(document.annotations, image: document.imageNaturalSize, margin: document.margin, grid: grid)
            for annotation in layout.annotations {
                guard let path = layout.paths[annotation.id], let box = layout.boxes[annotation.id] else { continue }
                drawLeader(context: context, path: path, style: document.style, annotationStyle: annotation.style)
                drawCanvasLabel(context: context, annotation: annotation, box: box, textColor: document.style.textColor.uiColor)
            }
        }
    }

    static func drawVectorLayer(context: GraphicsContext, layout: LayoutResult, circleMarks: [CircleMark], size: CGSize, style: AnnotationStyle, selectedID: UUID?) {
        for annotation in layout.annotations {
            guard let path = layout.paths[annotation.id] else { continue }
            drawLeader(context: context, path: path, style: style, annotationStyle: annotation.style, selected: annotation.id == selectedID)
        }

        for mark in circleMarks {
            drawCircleMark(context: context, mark: mark, size: size, style: style)
        }
    }

    static func arrowHead(from: CGPoint, to: CGPoint, length: CGFloat) -> (a: CGPoint, b: CGPoint) {
        let angle = atan2(to.y - from.y, to.x - from.x)
        let spread = 38 * CGFloat.pi / 180
        return (
            CGPoint(x: to.x - cos(angle - spread) * length, y: to.y - sin(angle - spread) * length),
            CGPoint(x: to.x - cos(angle + spread) * length, y: to.y - sin(angle + spread) * length)
        )
    }

    static func handCirclePoints(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, rotation: CGFloat, phase: CGFloat) -> [CGPoint] {
        let cosRotation = cos(rotation)
        let sinRotation = sin(rotation)
        return (0..<54).map { index in
            let t = CGFloat(index) / 54 * CGFloat.pi * 2
            let jitter = 1 + sin(t * 3 + phase) * 0.018 + cos(t * 5 - phase) * 0.012
            let x = cos(t) * rx * jitter
            let y = sin(t) * ry * (1 + cos(t * 4 + phase) * 0.01)
            return CGPoint(x: cx + x * cosRotation - y * sinRotation, y: cy + x * sinRotation + y * cosRotation)
        }
    }

    static func circleStrokeWidth(_ lineWidth: CGFloat) -> CGFloat {
        max(2, lineWidth)
    }

    private static func drawLeader(context: GraphicsContext, path: LeaderPath, style: AnnotationStyle, annotationStyle: ArrowStyle, selected: Bool) {
        let width = selected ? style.lineWidth + 0.6 : style.lineWidth
        let haloWidth = width + max(7, style.arrowSize * 0.18)
        let linePath = swiftUIPath(for: path)
        let strokeStyle = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        let haloStyle = StrokeStyle(lineWidth: haloWidth, lineCap: .round, lineJoin: .round)

        context.stroke(linePath, with: .color(.white.opacity(0.96)), style: haloStyle)
        context.stroke(linePath, with: .color(style.lineColor), style: strokeStyle)

        let samples = AnnotationLayout.pathSamples(path)
        let previous = samples.indices.contains(samples.count - 3) ? samples[samples.count - 3] : path.start
        let head = arrowHead(from: previous, to: path.target, length: style.arrowSize)
        drawArrowHead(context: context, target: path.target, head: head, arrowHeadStyle: style.arrowHeadStyle, color: .white.opacity(0.96), lineWidth: haloWidth, dotRadius: max(7, style.arrowSize * 0.5), isHalo: true)
        drawArrowHead(context: context, target: path.target, head: head, arrowHeadStyle: style.arrowHeadStyle, color: style.arrowColor, lineWidth: width, dotRadius: max(4, style.arrowSize * 0.38), isHalo: false)

        _ = annotationStyle
    }

    private static func drawArrowHead(
        context: GraphicsContext,
        target: CGPoint,
        head: (a: CGPoint, b: CGPoint),
        arrowHeadStyle: ArrowHeadStyle,
        color: Color,
        lineWidth: CGFloat,
        dotRadius: CGFloat,
        isHalo: Bool
    ) {
        switch arrowHeadStyle {
        case .dot:
            context.fill(Path(ellipseIn: CGRect(x: target.x - dotRadius, y: target.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)), with: .color(color))
        case .filled:
            var path = Path()
            path.move(to: target)
            path.addLine(to: head.a)
            path.addLine(to: head.b)
            path.closeSubpath()
            context.fill(path, with: .color(color))
            if isHalo {
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
            }
        case .open:
            var path = Path()
            path.move(to: head.a)
            path.addLine(to: target)
            path.addLine(to: head.b)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }

    private static func drawCircleMark(context: GraphicsContext, mark: CircleMark, size: CGSize, style: AnnotationStyle) {
        let rect = rectToPx(mark.rect, size: size)
        let cx = rect.midX
        let cy = rect.midY
        let rx = max(2, rect.width / 2)
        let ry = max(2, rect.height / 2)
        let width = circleStrokeWidth(style.circleLineWidth)
        let haloWidth = width + max(8, width * 0.55)
        let pathA = swiftUIPath(points: handCirclePoints(cx: cx, cy: cy, rx: rx, ry: ry, rotation: -0.05, phase: 0), close: true)
        let pathB = swiftUIPath(points: handCirclePoints(cx: cx + rx * 0.015, cy: cy - ry * 0.018, rx: rx * 0.98, ry: ry * 1.02, rotation: 0.07, phase: 1.7), close: true)

        context.stroke(pathA, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: haloWidth, lineCap: .round, lineJoin: .round))
        context.stroke(pathA, with: .color(style.circleColor), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        context.stroke(pathB, with: .color(.white.opacity(0.72)), style: StrokeStyle(lineWidth: max(3, haloWidth * 0.58), lineCap: .round, lineJoin: .round))
        context.stroke(pathB, with: .color(style.circleColor.opacity(0.58)), style: StrokeStyle(lineWidth: max(1.2, width * 0.58), lineCap: .round, lineJoin: .round))
    }

    private static func swiftUIPath(for leader: LeaderPath) -> Path {
        var path = Path()
        path.move(to: leader.start)
        if leader.kind == .curved, let c1 = leader.c1, let c2 = leader.c2 {
            path.addCurve(to: leader.target, control1: c1, control2: c2)
        } else {
            path.addLine(to: leader.target)
        }
        return path
    }

    private static func swiftUIPath(points: [CGPoint], close: Bool) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        if close { path.closeSubpath() }
        return path
    }

    private static func drawCircleMark(context: CGContext, mark: CircleMark, size: CGSize, style: AnnotationStyle) {
        let rect = rectToPx(mark.rect, size: size)
        let cx = rect.midX
        let cy = rect.midY
        let rx = max(2, rect.width / 2)
        let ry = max(2, rect.height / 2)
        let width = circleStrokeWidth(style.circleLineWidth)
        let pathA = handCirclePoints(cx: cx, cy: cy, rx: rx, ry: ry, rotation: -0.05, phase: 0)
        let pathB = handCirclePoints(cx: cx + rx * 0.015, cy: cy - ry * 0.018, rx: rx * 0.98, ry: ry * 1.02, rotation: 0.07, phase: 1.7)

        context.saveGState()
        applyStrokeShadow(context)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(width + max(8, width * 0.55))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        drawCirclePath(context: context, points: pathA)
        context.setAlpha(0.72)
        context.setLineWidth(max(3, (width + max(8, width * 0.55)) * 0.58))
        drawCirclePath(context: context, points: pathB)
        context.setAlpha(1)
        context.setStrokeColor(style.circleColor.uiColor.cgColor)
        context.setLineWidth(width)
        drawCirclePath(context: context, points: pathA)
        context.setAlpha(0.58)
        context.setLineWidth(max(1.2, width * 0.58))
        drawCirclePath(context: context, points: pathB)
        context.restoreGState()
    }

    private static func drawCirclePath(context: CGContext, points: [CGPoint]) {
        guard let first = points.first else { return }
        context.beginPath()
        context.move(to: first)
        for point in points.dropFirst() {
            context.addLine(to: point)
        }
        context.closePath()
        context.strokePath()
    }

    private static func drawLeader(context: CGContext, path: LeaderPath, style: AnnotationStyle, annotationStyle: ArrowStyle) {
        context.saveGState()
        applyStrokeShadow(context)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        func drawLine() {
            context.beginPath()
            context.move(to: path.start)
            if annotationStyle == .curved, let c1 = path.c1, let c2 = path.c2 {
                context.addCurve(to: path.target, control1: c1, control2: c2)
            } else {
                context.addLine(to: path.target)
            }
            context.strokePath()
        }

        let haloWidth = style.lineWidth + max(7, style.arrowSize * 0.18)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(haloWidth)
        drawLine()
        context.setStrokeColor(style.lineColor.uiColor.cgColor)
        context.setLineWidth(style.lineWidth)
        drawLine()

        let samples = AnnotationLayout.pathSamples(path)
        let previous = samples.indices.contains(samples.count - 3) ? samples[samples.count - 3] : path.start
        let head = arrowHead(from: previous, to: path.target, length: style.arrowSize)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setFillColor(UIColor.white.cgColor)
        context.setLineWidth(haloWidth)
        drawArrowHead(context: context, target: path.target, head: head, arrowHeadStyle: style.arrowHeadStyle, dotRadius: max(7, style.arrowSize * 0.5), isHalo: true)
        context.setStrokeColor(style.arrowColor.uiColor.cgColor)
        context.setFillColor(style.arrowColor.uiColor.cgColor)
        context.setLineWidth(style.lineWidth)
        drawArrowHead(context: context, target: path.target, head: head, arrowHeadStyle: style.arrowHeadStyle, dotRadius: max(4, style.arrowSize * 0.38), isHalo: false)
        context.restoreGState()
    }

    private static func drawArrowHead(
        context: CGContext,
        target: CGPoint,
        head: (a: CGPoint, b: CGPoint),
        arrowHeadStyle: ArrowHeadStyle,
        dotRadius: CGFloat,
        isHalo: Bool
    ) {
        switch arrowHeadStyle {
        case .dot:
            context.fillEllipse(in: CGRect(x: target.x - dotRadius, y: target.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
        case .filled:
            context.beginPath()
            context.move(to: target)
            context.addLine(to: head.a)
            context.addLine(to: head.b)
            context.closePath()
            if isHalo {
                context.drawPath(using: .fillStroke)
            } else {
                context.drawPath(using: .fillStroke)
            }
        case .open:
            context.beginPath()
            context.move(to: head.a)
            context.addLine(to: target)
            context.addLine(to: head.b)
            context.strokePath()
        }
    }

    private static func drawCanvasLabel(context: CGContext, annotation: Annotation, box: LabelBox, textColor: UIColor) {
        let metrics = textMetrics(annotation.text, fontSize: annotation.fontSize, boxWidth: annotation.labelWidth)
        let radius = max(4, annotation.fontSize * 0.22)
        let rect = box.rect
        context.saveGState()
        context.setFillColor(UIColor.white.withAlphaComponent(0.94).cgColor)
        context.setShadow(offset: CGSize(width: 0, height: 6), blur: 14, color: UIColor(red: 22 / 255, green: 20 / 255, blue: 18 / 255, alpha: 0.14).cgColor)
        roundedRectPath(context: context, rect: rect, radius: radius)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0)
        context.setStrokeColor(textColor.cgColor)
        context.setLineWidth(1)
        roundedRectPath(context: context, rect: rect, radius: radius)
        context.strokePath()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: annotation.fontSize, weight: .bold),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        for (index, line) in metrics.lines.enumerated() {
            let point = CGPoint(x: rect.minX + annotation.fontSize * 0.4, y: rect.minY + annotation.fontSize * 0.22 + CGFloat(index) * annotation.fontSize * 1.22)
            NSString(string: line).draw(at: point, withAttributes: attributes)
        }
        context.restoreGState()
    }

    private static func roundedRectPath(context: CGContext, rect: CGRect, radius: CGFloat) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: min(radius, rect.width / 2, rect.height / 2))
        context.addPath(path.cgPath)
    }

    private static func applyStrokeShadow(_ context: CGContext) {
        context.setShadow(offset: .zero, blur: 10, color: UIColor.white.withAlphaComponent(0.95).cgColor)
    }
}
