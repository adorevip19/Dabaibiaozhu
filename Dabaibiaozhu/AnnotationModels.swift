import SwiftUI
import UIKit

enum ArrowStyle: String, CaseIterable, Identifiable {
    case curved
    case straight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .curved: return "弯线"
        case .straight: return "直线"
        }
    }
}

enum ArrowHeadStyle: String, CaseIterable, Identifiable {
    case open
    case filled
    case dot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: return "开放"
        case .filled: return "实心"
        case .dot: return "圆点"
        }
    }
}

enum EditorMode: String, CaseIterable, Identifiable {
    case annotate
    case circle
    case pan
    case readonly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .annotate: return "标注"
        case .circle: return "圈注"
        case .pan: return "移动"
        case .readonly: return "只读"
        }
    }

    var systemImage: String {
        switch self {
        case .annotate: return "cursorarrow"
        case .circle: return "circle.dashed"
        case .pan: return "hand.draw"
        case .readonly: return "eye"
        }
    }

    var allowsEditing: Bool {
        self != .pan && self != .readonly
    }

    var pansCanvas: Bool {
        self == .pan || self == .readonly
    }
}

enum CandidateSide {
    case left
    case right
    case top
    case bottom
    case inside
}

struct Margin: Equatable {
    var left: CGFloat
    var right: CGFloat
    var top: CGFloat
    var bottom: CGFloat
}

struct Annotation: Identifiable, Equatable {
    var id = UUID()
    var target: CGPoint
    var label: CGPoint
    var text: String
    var style: ArrowStyle
    var fontSize: CGFloat
    var labelWidth: CGFloat
    var manuallyMoved: Bool
}

struct CircleMark: Identifiable, Equatable {
    var id = UUID()
    var rect: CGRect
}

struct CanvasViewState: Equatable {
    var scale: CGFloat
    var offset: CGPoint
}

struct AnnotationStyle {
    var lineWidth: CGFloat = AnnotationConstants.defaultLineWidth
    var arrowSize: CGFloat = AnnotationConstants.defaultArrowSize
    var arrowHeadStyle: ArrowHeadStyle = .open
    var lineColor: Color = AnnotationConstants.red
    var arrowColor: Color = AnnotationConstants.red
    var textColor: Color = AnnotationConstants.red
    var circleColor: Color = AnnotationConstants.red
    var circleLineWidth: CGFloat = AnnotationConstants.defaultCircleLineWidth
}

struct AnnotationDocument {
    var sourceImage: UIImage?
    var imageNaturalSize: CGSize = .zero
    var annotations: [Annotation] = []
    var circleMarks: [CircleMark] = []
    var view = CanvasViewState(scale: 1, offset: .zero)
    var mode: EditorMode = .annotate
    var defaultStyle: ArrowStyle = .straight
    var defaultFontSize: CGFloat = AnnotationConstants.defaultFontSize
    var style = AnnotationStyle()
    var margin = Margin(left: 100, right: 100, top: 80, bottom: 80)

    var hasImage: Bool { sourceImage != nil && imageNaturalSize.width > 0 && imageNaturalSize.height > 0 }
}

struct LabelMetrics {
    var width: CGFloat
    var height: CGFloat
    var lines: [String]
}

struct LabelBox: Equatable {
    var id: UUID
    var rect: CGRect
    var side: CandidateSide
    var anchor: CGPoint
}

struct LeaderPath: Equatable {
    var kind: ArrowStyle
    var start: CGPoint
    var target: CGPoint
    var c1: CGPoint?
    var c2: CGPoint?
}

struct LayoutResult {
    var annotations: [Annotation]
    var boxes: [UUID: LabelBox]
    var paths: [UUID: LeaderPath]
}

enum AnnotationConstants {
    static let red = Color(red: 216 / 255, green: 66 / 255, blue: 58 / 255)
    static let minZoom: CGFloat = 0.08
    static let maxZoom: CGFloat = 8
    static let panPadding: CGFloat = 80
    static let lineWidthMin: CGFloat = 1
    static let lineWidthMax: CGFloat = 16
    static let defaultLineWidth: CGFloat = 11.5
    static let circleLineWidthMin: CGFloat = 2
    static let circleLineWidthMax: CGFloat = 20
    static let defaultCircleLineWidth: CGFloat = 12.5
    static let fontSizeMin: CGFloat = 14
    static let fontSizeMax: CGFloat = 96
    static let defaultFontSize: CGFloat = 32
    static let arrowSizeMin: CGFloat = 10
    static let arrowSizeMax: CGFloat = 96
    static let defaultArrowSize: CGFloat = 42
}

func clamp<T: Comparable>(_ value: T, _ minValue: T, _ maxValue: T) -> T {
    min(max(value, minValue), maxValue)
}

func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
}

func contentSize(image: CGSize, margin: Margin) -> CGSize {
    CGSize(width: image.width + margin.left + margin.right, height: image.height + margin.top + margin.bottom)
}

func normToPx(_ point: CGPoint, size: CGSize) -> CGPoint {
    CGPoint(x: point.x * size.width, y: point.y * size.height)
}

func pxToNorm(_ point: CGPoint, size: CGSize) -> CGPoint {
    CGPoint(x: size.width == 0 ? 0 : point.x / size.width, y: size.height == 0 ? 0 : point.y / size.height)
}

func rectOverlapArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
    let intersection = a.intersection(b)
    if intersection.isNull { return 0 }
    return intersection.width * intersection.height
}

func linesIntersect(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
    func ccw(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> Bool {
        (p3.y - p1.y) * (p2.x - p1.x) > (p2.y - p1.y) * (p3.x - p1.x)
    }
    return ccw(a, c, d) != ccw(b, c, d) && ccw(a, b, c) != ccw(a, b, d)
}

func segmentSamples(_ a: CGPoint, _ b: CGPoint, count: Int = 24) -> [CGPoint] {
    guard count > 1 else { return [a] }
    return (0..<count).map { index in
        let t = CGFloat(index) / CGFloat(count - 1)
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}

func cubicPoint(_ a: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
    let mt = 1 - t
    return CGPoint(
        x: pow(mt, 3) * a.x + 3 * pow(mt, 2) * t * c1.x + 3 * mt * pow(t, 2) * c2.x + pow(t, 3) * b.x,
        y: pow(mt, 3) * a.y + 3 * pow(mt, 2) * t * c1.y + 3 * mt * pow(t, 2) * c2.y + pow(t, 3) * b.y
    )
}

func cubicSamples(_ a: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ b: CGPoint, count: Int = 32) -> [CGPoint] {
    guard count > 1 else { return [a] }
    return (0..<count).map { index in
        cubicPoint(a, c1, c2, b, CGFloat(index) / CGFloat(count - 1))
    }
}

func textMetrics(_ text: String, fontSize: CGFloat, boxWidth: CGFloat? = nil) -> LabelMetrics {
    let fallbackWidth: CGFloat = 300
    let maximumWidth: CGFloat = 620
    let targetWidth = (boxWidth ?? 0) > 0 ? (boxWidth ?? fallbackWidth) : fallbackWidth
    let horizontalPadding = fontSize * 0.8
    let maxTextWidth = max(24, min(maximumWidth, targetWidth) - horizontalPadding)
    let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
    let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "标注" : text.trimmingCharacters(in: .whitespacesAndNewlines)
    let words = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    var lines: [String] = []

    func measuredWidth(_ value: String) -> CGFloat {
        (value as NSString).size(withAttributes: [.font: font]).width
    }

    func appendCharacterWrapped(_ value: String) {
        var current = ""
        for character in value {
            let next = current + String(character)
            if !current.isEmpty && measuredWidth(next) > maxTextWidth {
                lines.append(current)
                current = String(character)
            } else {
                current = next
            }
        }
        if !current.isEmpty { lines.append(current) }
    }

    if words.count <= 1 {
        appendCharacterWrapped(raw)
    } else {
        var line = ""
        for word in words {
            let next = line.isEmpty ? word : "\(line) \(word)"
            if measuredWidth(next) > maxTextWidth && !line.isEmpty {
                lines.append(line)
                if measuredWidth(word) > maxTextWidth {
                    appendCharacterWrapped(word)
                    line = ""
                } else {
                    line = word
                }
            } else {
                line = next
            }
        }
        if !line.isEmpty { lines.append(line) }
    }

    if lines.isEmpty { lines = ["标注"] }

    let measuredLineWidth = max(lines.map(measuredWidth).max() ?? fontSize * 2, fontSize * 2)
    let naturalWidth = ceil(measuredLineWidth + horizontalPadding)
    let width = (boxWidth ?? 0) > 0 ? max(90, boxWidth ?? fallbackWidth) : clamp(naturalWidth, 160, maximumWidth)
    let height = CGFloat(lines.count) * fontSize * 1.22 + fontSize * 0.5
    return LabelMetrics(width: width, height: height, lines: lines)
}

func defaultLabelWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
    let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "标注" : text.trimmingCharacters(in: .whitespacesAndNewlines)
    let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
    let measured = (raw as NSString).size(withAttributes: [.font: font]).width + fontSize * 0.9
    return clamp(ceil(measured), 220, 620)
}

func rectFromContentPoints(_ a: CGPoint, _ b: CGPoint, size: CGSize) -> CGRect {
    let x = min(a.x, b.x)
    let y = min(a.y, b.y)
    return CGRect(
        x: size.width == 0 ? 0 : x / size.width,
        y: size.height == 0 ? 0 : y / size.height,
        width: size.width == 0 ? 0 : abs(a.x - b.x) / size.width,
        height: size.height == 0 ? 0 : abs(a.y - b.y) / size.height
    )
}

func rectToPx(_ rect: CGRect, size: CGSize) -> CGRect {
    CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
}

func fitView(content: CGSize, viewport: CGSize) -> CanvasViewState {
    guard content.width > 0, content.height > 0, viewport.width > 0, viewport.height > 0 else {
        return CanvasViewState(scale: 1, offset: .zero)
    }
    let scale = clamp(min(viewport.width / content.width, viewport.height / content.height) * 0.92, AnnotationConstants.minZoom, AnnotationConstants.maxZoom)
    let scaledHeight = content.height * scale
    let verticalWhitespace = viewport.height - scaledHeight
    let yOffset = verticalWhitespace > 140 ? min(max(viewport.height * 0.08, 28), 72) : verticalWhitespace / 2
    return CanvasViewState(
        scale: scale,
        offset: CGPoint(x: (viewport.width - content.width * scale) / 2, y: yOffset)
    )
}

func clampView(_ view: CanvasViewState, content: CGSize, viewport: CGSize) -> CanvasViewState {
    let scale = clamp(view.scale, AnnotationConstants.minZoom, AnnotationConstants.maxZoom)
    guard content.width > 0, content.height > 0, viewport.width > 0, viewport.height > 0 else {
        return CanvasViewState(scale: scale, offset: view.offset)
    }
    let scaledWidth = content.width * scale
    let scaledHeight = content.height * scale
    let minX = scaledWidth <= viewport.width ? viewport.width - scaledWidth - AnnotationConstants.panPadding : viewport.width - scaledWidth
    let maxX = scaledWidth <= viewport.width ? AnnotationConstants.panPadding : 0
    let minY = scaledHeight <= viewport.height ? viewport.height - scaledHeight - AnnotationConstants.panPadding : viewport.height - scaledHeight
    let maxY = scaledHeight <= viewport.height ? AnnotationConstants.panPadding : 0
    return CanvasViewState(
        scale: scale,
        offset: CGPoint(x: clamp(view.offset.x, minX, maxX), y: clamp(view.offset.y, minY, maxY))
    )
}

extension Color {
    var uiColor: UIColor { UIColor(self) }
}

extension UIImage {
    func normalizedForAnnotation() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
