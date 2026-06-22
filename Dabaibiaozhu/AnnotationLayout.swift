import CoreGraphics
import Foundation

enum AnnotationLayout {
    static func computeAutoMargin(image: CGSize, annotations: [Annotation], defaultFontSize: CGFloat) -> Margin {
        guard image.width > 0, image.height > 0 else {
            return Margin(left: 80, right: 80, top: 64, bottom: 64)
        }
        let longest = max(
            120,
            annotations.map { textMetrics($0.text, fontSize: $0.fontSize, boxWidth: $0.labelWidth).width }.max() ?? 120
        )
        let maxFont = max(defaultFontSize, annotations.map(\.fontSize).max() ?? defaultFontSize)
        let countBoost = min(CGFloat(90), CGFloat(annotations.count) * 8)
        let x = ceil(clamp(longest + maxFont * 2 + countBoost, image.width * 0.14, image.width * 0.38))
        let y = ceil(clamp(maxFont * 4.2 + countBoost * 0.7, image.height * 0.12, image.height * 0.3))
        return Margin(left: x, right: x, top: y, bottom: y)
    }

    static func layoutAnnotations(
        _ annotations: [Annotation],
        image: CGSize,
        margin: Margin,
        grid: CostGrid
    ) -> LayoutResult {
        let size = contentSize(image: image, margin: margin)
        var placed: [UUID: (box: LabelBox, path: LeaderPath, samples: [CGPoint])] = [:]
        var updated = annotations

        for annotation in updated.filter(\.manuallyMoved) {
            let box = labelBox(for: annotation, size: size, margin: margin)
            let path = bestPath(start: box.anchor, target: normToPx(annotation.target, size: size), kind: annotation.style, grid: grid, size: size)
            placed[annotation.id] = (box, path, pathSamples(path))
        }

        let automaticIDs = updated
            .filter { !$0.manuallyMoved }
            .sorted {
                distance(normToPx($0.target, size: size), CGPoint(x: size.width / 2, y: size.height / 2)) <
                    distance(normToPx($1.target, size: size), CGPoint(x: size.width / 2, y: size.height / 2))
            }
            .map(\.id)

        for id in automaticIDs {
            guard let index = updated.firstIndex(where: { $0.id == id }) else { continue }
            let best = chooseBestCandidate(annotation: updated[index], size: size, margin: margin, grid: grid, placed: placed)
            updated[index].label = pxToNorm(CGPoint(x: best.box.rect.midX, y: best.box.rect.midY), size: size)
            placed[id] = (best.box, best.path, best.samples)
        }

        for _ in 0..<3 {
            var improved = false
            for id in automaticIDs {
                guard let index = updated.firstIndex(where: { $0.id == id }),
                      let current = placed[id] else { continue }
                var without = placed
                without[id] = nil
                let best = chooseBestCandidate(annotation: updated[index], size: size, margin: margin, grid: grid, placed: without)
                let currentScore = scoreCandidate(
                    box: current.box,
                    path: current.path,
                    samples: current.samples,
                    annotation: updated[index],
                    size: size,
                    margin: margin,
                    grid: grid,
                    placed: without
                )
                if best.score + 4 < currentScore {
                    updated[index].label = pxToNorm(CGPoint(x: best.box.rect.midX, y: best.box.rect.midY), size: size)
                    placed[id] = (best.box, best.path, best.samples)
                    improved = true
                }
            }
            if !improved { break }
        }

        var boxes: [UUID: LabelBox] = [:]
        var paths: [UUID: LeaderPath] = [:]
        for annotation in updated {
            if let item = placed[annotation.id] {
                boxes[annotation.id] = item.box
                paths[annotation.id] = item.path
            }
        }
        return LayoutResult(annotations: updated, boxes: boxes, paths: paths)
    }

    static func labelBox(for annotation: Annotation, size: CGSize, margin: Margin) -> LabelBox {
        let metrics = textMetrics(annotation.text, fontSize: annotation.fontSize, boxWidth: annotation.labelWidth)
        let center = normToPx(annotation.label, size: size)
        let x = clamp(center.x - metrics.width / 2, 8, max(8, size.width - metrics.width - 8))
        let y = clamp(center.y - metrics.height / 2, 8, max(8, size.height - metrics.height - 8))
        return makeBox(
            id: annotation.id,
            x: x,
            y: y,
            width: metrics.width,
            height: metrics.height,
            side: inferSide(center: center, size: size, margin: margin),
            target: normToPx(annotation.target, size: size)
        )
    }

    static func bestPath(start: CGPoint, target: CGPoint, kind: ArrowStyle, grid: CostGrid, size: CGSize) -> LeaderPath {
        guard kind == .curved else {
            return LeaderPath(kind: kind, start: start, target: target)
        }

        let dx = target.x - start.x
        let dy = target.y - start.y
        let sign: CGFloat = dx >= 0 ? 1 : -1
        let variants: [(path: LeaderPath, cost: CGFloat)] = [-0.28, -0.14, 0, 0.14, 0.28].map { bend in
            let midX = start.x + dx * 0.5
            let offset = max(24, min(180, abs(dx) * 0.22 + abs(dy) * 0.12)) * CGFloat(bend)
            let c1 = CGPoint(x: midX + sign * abs(offset), y: start.y)
            let c2 = CGPoint(x: midX - sign * abs(offset), y: target.y)
            let path = LeaderPath(kind: kind, start: start, target: target, c1: c1, c2: c2)
            return (path, sampleCost(cubicSamples(start, c1, c2, target), grid: grid, size: size))
        }
        return variants.min(by: { $0.cost < $1.cost })?.path ?? LeaderPath(kind: kind, start: start, target: target)
    }

    static func pathSamples(_ path: LeaderPath) -> [CGPoint] {
        if path.kind == .curved, let c1 = path.c1, let c2 = path.c2 {
            return cubicSamples(path.start, c1, c2, path.target)
        }
        return segmentSamples(path.start, path.target)
    }

    private static func chooseBestCandidate(
        annotation: Annotation,
        size: CGSize,
        margin: Margin,
        grid: CostGrid,
        placed: [UUID: (box: LabelBox, path: LeaderPath, samples: [CGPoint])]
    ) -> (box: LabelBox, path: LeaderPath, samples: [CGPoint], score: CGFloat) {
        let candidates = generateCandidates(annotation: annotation, size: size, margin: margin)
        var best: (box: LabelBox, path: LeaderPath, samples: [CGPoint], score: CGFloat)?

        for box in candidates {
            let target = normToPx(annotation.target, size: size)
            let path = bestPath(start: box.anchor, target: target, kind: annotation.style, grid: grid, size: size)
            let samples = pathSamples(path)
            let score = scoreCandidate(box: box, path: path, samples: samples, annotation: annotation, size: size, margin: margin, grid: grid, placed: placed)
            if best == nil || score < best!.score {
                best = (box, path, samples, score)
            }
        }

        return best ?? fallbackCandidate(annotation: annotation, size: size, margin: margin, grid: grid, placed: placed)
    }

    private static func fallbackCandidate(
        annotation: Annotation,
        size: CGSize,
        margin: Margin,
        grid: CostGrid,
        placed: [UUID: (box: LabelBox, path: LeaderPath, samples: [CGPoint])]
    ) -> (box: LabelBox, path: LeaderPath, samples: [CGPoint], score: CGFloat) {
        let metrics = textMetrics(annotation.text, fontSize: annotation.fontSize, boxWidth: annotation.labelWidth)
        let target = normToPx(annotation.target, size: size)
        let pad: CGFloat = 14
        let fallbackBoxes = projectedEdgeBoxes(id: annotation.id, target: target, metrics: metrics, size: size, margin: margin, pad: pad)
        let box = fallbackBoxes.min { lhs, rhs in
            distance(lhs.anchor, target) < distance(rhs.anchor, target)
        } ?? makeBox(
            id: annotation.id,
            x: clamp(target.x - metrics.width / 2, 8, max(8, size.width - metrics.width - 8)),
            y: clamp(target.y - metrics.height / 2, 8, max(8, size.height - metrics.height - 8)),
            width: metrics.width,
            height: metrics.height,
            side: .inside,
            target: target
        )
        let path = bestPath(start: box.anchor, target: target, kind: annotation.style, grid: grid, size: size)
        let samples = pathSamples(path)
        return (box, path, samples, scoreCandidate(box: box, path: path, samples: samples, annotation: annotation, size: size, margin: margin, grid: grid, placed: placed))
    }

    private static func generateCandidates(annotation: Annotation, size: CGSize, margin: Margin) -> [LabelBox] {
        let metrics = textMetrics(annotation.text, fontSize: annotation.fontSize, boxWidth: annotation.labelWidth)
        var candidates: [LabelBox] = []
        let pad: CGFloat = 14
        let target = normToPx(annotation.target, size: size)
        candidates.append(contentsOf: projectedEdgeBoxes(id: annotation.id, target: target, metrics: metrics, size: size, margin: margin, pad: pad))

        let verticalSlots = max(4, min(12, Int(floor(size.height / max(metrics.height + 18, 1)))))
        let horizontalSlots = max(3, min(10, Int(floor(size.width / max(metrics.width + 24, 1)))))

        for index in 0..<verticalSlots {
            let y = lerp(12, size.height - metrics.height - 12, verticalSlots == 1 ? 0.5 : CGFloat(index) / CGFloat(verticalSlots - 1))
            candidates.append(makeBox(id: annotation.id, x: margin.left - metrics.width - pad, y: y, width: metrics.width, height: metrics.height, side: .left))
            candidates.append(makeBox(id: annotation.id, x: size.width - margin.right + pad, y: y, width: metrics.width, height: metrics.height, side: .right))
        }

        for index in 0..<horizontalSlots {
            let x = lerp(16, size.width - metrics.width - 16, horizontalSlots == 1 ? 0.5 : CGFloat(index) / CGFloat(horizontalSlots - 1))
            candidates.append(makeBox(id: annotation.id, x: x, y: margin.top - metrics.height - pad, width: metrics.width, height: metrics.height, side: .top))
            candidates.append(makeBox(id: annotation.id, x: x, y: size.height - margin.bottom + pad, width: metrics.width, height: metrics.height, side: .bottom))
        }

        return candidates.filter { box in
            box.rect.minX >= 0 &&
                box.rect.minY >= 0 &&
                box.rect.maxX <= size.width &&
                box.rect.maxY <= size.height
        }
    }

    private static func projectedEdgeBoxes(id: UUID, target: CGPoint, metrics: LabelMetrics, size: CGSize, margin: Margin, pad: CGFloat) -> [LabelBox] {
        let topX = clamp(target.x - metrics.width / 2, 8, max(8, size.width - metrics.width - 8))
        let bottomX = topX
        let leftY = clamp(target.y - metrics.height / 2, 8, max(8, size.height - metrics.height - 8))
        let rightY = leftY
        return [
            makeBox(id: id, x: topX, y: margin.top - metrics.height - pad, width: metrics.width, height: metrics.height, side: .top),
            makeBox(id: id, x: bottomX, y: size.height - margin.bottom + pad, width: metrics.width, height: metrics.height, side: .bottom),
            makeBox(id: id, x: margin.left - metrics.width - pad, y: leftY, width: metrics.width, height: metrics.height, side: .left),
            makeBox(id: id, x: size.width - margin.right + pad, y: rightY, width: metrics.width, height: metrics.height, side: .right)
        ]
    }

    private static func scoreCandidate(
        box: LabelBox,
        path: LeaderPath,
        samples: [CGPoint],
        annotation: Annotation,
        size: CGSize,
        margin: Margin,
        grid: CostGrid,
        placed: [UUID: (box: LabelBox, path: LeaderPath, samples: [CGPoint])]
    ) -> CGFloat {
        let target = normToPx(annotation.target, size: size)
        let leaderDistance = distance(box.anchor, target)
        let leaderLength = leaderDistance * 0.42
        let subjectCross = sampleCost(samples, grid: grid, size: size) * 220
        let labelBusy = rectCost(box.rect, grid: grid, size: size) * (box.side == .inside ? 42 : 45)
        let farPull = pow(leaderDistance / max(1, min(size.width, size.height)), 2) * 380
        let edgeDetour = edgeDetourCost(side: box.side, target: target, size: size, margin: margin) * 1.15
        var overlap: CGFloat = 0
        var crosses: CGFloat = 0
        var sameSide: CGFloat = 0

        for item in placed.values {
            overlap += rectOverlapArea(box.rect, item.box.rect) / max(1, min(box.rect.width * box.rect.height, item.box.rect.width * item.box.rect.height))
            if item.box.side == box.side { sameSide += 1 }
            if pathsCross(samples, item.samples) { crosses += 1 }
        }

        let oldCenter = normToPx(annotation.label, size: size)
        let newCenter = CGPoint(x: box.rect.midX, y: box.rect.midY)
        let displacement = annotation.label.x != 0 || annotation.label.y != 0 ? distance(oldCenter, newCenter) * 0.07 : 0
        let sideAffinity = sideAffinityCost(side: box.side, target: target, size: size) * 26
        return leaderLength + farPull + edgeDetour + subjectCross + labelBusy + overlap * 1000 + crosses * 260 + sameSide * 16 + displacement + sideAffinity
    }

    private static func edgeDetourCost(side: CandidateSide, target: CGPoint, size: CGSize, margin: Margin) -> CGFloat {
        guard side != .inside else { return min(size.width, size.height) }
        let nearest = min(
            edgeDistance(side: .left, target: target, size: size, margin: margin),
            edgeDistance(side: .right, target: target, size: size, margin: margin),
            edgeDistance(side: .top, target: target, size: size, margin: margin),
            edgeDistance(side: .bottom, target: target, size: size, margin: margin)
        )
        return max(0, edgeDistance(side: side, target: target, size: size, margin: margin) - nearest)
    }

    private static func edgeDistance(side: CandidateSide, target: CGPoint, size: CGSize, margin: Margin) -> CGFloat {
        switch side {
        case .left:
            return abs(target.x - margin.left)
        case .right:
            return abs((size.width - margin.right) - target.x)
        case .top:
            return abs(target.y - margin.top)
        case .bottom:
            return abs((size.height - margin.bottom) - target.y)
        case .inside:
            return min(size.width, size.height)
        }
    }

    private static func makeBox(id: UUID, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, side: CandidateSide, target: CGPoint? = nil) -> LabelBox {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        let anchor: CGPoint
        switch side {
        case .left:
            anchor = CGPoint(x: rect.maxX, y: rect.midY)
        case .right:
            anchor = CGPoint(x: rect.minX, y: rect.midY)
        case .top:
            anchor = CGPoint(x: rect.midX, y: rect.maxY)
        case .bottom:
            anchor = CGPoint(x: rect.midX, y: rect.minY)
        case .inside:
            if let target {
                anchor = anchorPoint(on: rect, toward: target)
            } else {
                anchor = CGPoint(x: rect.midX, y: rect.midY)
            }
        }
        return LabelBox(id: id, rect: rect, side: side, anchor: anchor)
    }

    private static func anchorPoint(on rect: CGRect, toward target: CGPoint) -> CGPoint {
        let clampedX = clamp(target.x, rect.minX, rect.maxX)
        let clampedY = clamp(target.y, rect.minY, rect.maxY)
        let distances: [(point: CGPoint, distance: CGFloat)] = [
            (CGPoint(x: rect.minX, y: clampedY), abs(target.x - rect.minX)),
            (CGPoint(x: rect.maxX, y: clampedY), abs(target.x - rect.maxX)),
            (CGPoint(x: clampedX, y: rect.minY), abs(target.y - rect.minY)),
            (CGPoint(x: clampedX, y: rect.maxY), abs(target.y - rect.maxY))
        ]
        return distances.min { $0.distance < $1.distance }?.point ?? CGPoint(x: rect.midX, y: rect.midY)
    }

    private static func rectCost(_ rect: CGRect, grid: CostGrid, size: CGSize) -> CGFloat {
        var total: CGFloat = 0
        var count: CGFloat = 0
        stride(from: rect.minY, through: rect.maxY, by: max(8, rect.height / 4)).forEach { y in
            stride(from: rect.minX, through: rect.maxX, by: max(8, rect.width / 5)).forEach { x in
                total += grid.sample(nx: x / size.width, ny: y / size.height)
                count += 1
            }
        }
        return count > 0 ? total / count : 0
    }

    private static func sampleCost(_ samples: [CGPoint], grid: CostGrid, size: CGSize) -> CGFloat {
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(CGFloat(0)) { sum, point in
            sum + grid.sample(nx: point.x / size.width, ny: point.y / size.height)
        } / CGFloat(samples.count)
    }

    private static func pathsCross(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
        var i = 1
        while i < a.count {
            var j = 1
            while j < b.count {
                if linesIntersect(a[i - 1], a[i], b[j - 1], b[j]) { return true }
                j += 2
            }
            i += 2
        }
        return false
    }

    private static func inferSide(center: CGPoint, size: CGSize, margin: Margin) -> CandidateSide {
        if center.x < margin.left { return .left }
        if center.x > size.width - margin.right { return .right }
        if center.y < margin.top { return .top }
        if center.y > size.height - margin.bottom { return .bottom }
        return .inside
    }

    private static func sideAffinityCost(side: CandidateSide, target: CGPoint, size: CGSize) -> CGFloat {
        let left = target.x / size.width
        let right = 1 - left
        let top = target.y / size.height
        let bottom = 1 - top
        switch side {
        case .left: return left
        case .right: return right
        case .top: return top
        case .bottom: return bottom
        case .inside: return 1.2
        }
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }
}
