import AppKit
import CoreGraphics
import CoreImage

final class AnnotationRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func makePixelatedImage(from cgImage: CGImage, scaleFactor: CGFloat) -> CGImage? {
        let ciImage = CIImage(cgImage: cgImage)
        let extent = ciImage.extent
        let clamped = ciImage.clampedToExtent()

        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(max(8.0, 12.0 * scaleFactor), forKey: kCIInputScaleKey)

        guard let output = filter.outputImage?.cropped(to: extent) else { return nil }
        return ciContext.createCGImage(output, from: extent)
    }

    static func draw(
        annotations: [AnnotationItem],
        in context: CGContext,
        canvasBounds: CGRect,
        mosaicImage: CGImage?
    ) {
        for item in annotations {
            draw(item: item, in: context, canvasBounds: canvasBounds, mosaicImage: mosaicImage)
        }
    }

    static func draw(
        item: AnnotationItem,
        in context: CGContext,
        canvasBounds: CGRect,
        mosaicImage: CGImage?
    ) {
        context.saveGState()
        defer { context.restoreGState() }

        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch item.tool {
        case .none:
            break

        case .rect:
            let rect = normalizedRect(from: item.startPoint, to: item.endPoint)
            context.setStrokeColor(item.color.cgColor)
            context.setLineWidth(item.lineWidth)
            context.stroke(rect)

        case .ellipse:
            let rect = normalizedRect(from: item.startPoint, to: item.endPoint)
            context.setStrokeColor(item.color.cgColor)
            context.setLineWidth(item.lineWidth)
            context.strokeEllipse(in: rect)

        case .arrow:
            drawArrow(
                from: item.startPoint,
                to: item.endPoint,
                color: item.color,
                lineWidth: item.lineWidth,
                in: context
            )

        case .brush:
            guard item.points.count >= 2 else { return }
            context.setStrokeColor(item.color.cgColor)
            context.setLineWidth(item.lineWidth)
            context.beginPath()
            context.move(to: item.points[0])
            for pt in item.points.dropFirst() {
                context.addLine(to: pt)
            }
            context.strokePath()

        case .mosaic:
            guard item.points.count >= 2, let mosaicImage = mosaicImage else { return }
            let path = CGMutablePath()
            path.move(to: item.points[0])
            for pt in item.points.dropFirst() {
                path.addLine(to: pt)
            }
            let mosaicWidth = max(14, item.lineWidth * 4.5)
            let stroked = path.copy(
                strokingWithWidth: mosaicWidth,
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 10
            )
            context.addPath(stroked)
            context.clip()
            context.draw(mosaicImage, in: canvasBounds)

        case .text:
            guard !item.text.isEmpty else { return }
            let font = NSFont.systemFont(ofSize: item.fontSize, weight: .semibold)
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
            shadow.shadowBlurRadius = 2.5
            shadow.shadowOffset = NSSize(width: 0, height: -1)

            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: item.color,
                .shadow: shadow
            ]

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            (item.text as NSString).draw(at: item.startPoint, withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat,
        in context: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(length * 0.45, max(14, lineWidth * 4.2))
        let headHalfWidth = headLength * 0.48
        let shaftTailWidth = max(1.2, lineWidth * 0.45)
        let shaftNeckWidth = max(2.2, lineWidth * 1.15)
        let neckLength = max(0, length - headLength * 0.72)

        context.translateBy(x: start.x, y: start.y)
        context.rotate(by: angle)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -shaftTailWidth / 2))
        path.addLine(to: CGPoint(x: neckLength, y: -shaftNeckWidth / 2))
        path.addLine(to: CGPoint(x: length - headLength, y: -headHalfWidth))
        path.addLine(to: CGPoint(x: length, y: 0))
        path.addLine(to: CGPoint(x: length - headLength, y: headHalfWidth))
        path.addLine(to: CGPoint(x: neckLength, y: shaftNeckWidth / 2))
        path.addLine(to: CGPoint(x: 0, y: shaftTailWidth / 2))
        path.closeSubpath()

        context.setFillColor(color.cgColor)
        context.addPath(path)
        context.fillPath()
    }

    static func normalizedRect(from p1: CGPoint, to p2: CGPoint) -> CGRect {
        CGRect(
            x: min(p1.x, p2.x),
            y: min(p1.y, p2.y),
            width: abs(p2.x - p1.x),
            height: abs(p2.y - p1.y)
        )
    }

    static func renderCroppedImage(
        sourceImage: CGImage,
        canvasBounds: CGRect,
        selectionRect: CGRect,
        annotations: [AnnotationItem],
        mosaicImage: CGImage?,
        screenScale: CGFloat,
        highDPI: Bool
    ) -> (cgImage: CGImage, logicalSize: CGSize)? {
        let clamped = selectionRect.intersection(canvasBounds).integral
        guard clamped.width >= 1, clamped.height >= 1 else { return nil }

        let outputScale = highDPI ? screenScale : 1.0
        let pixelWidth = max(1, Int((clamped.width * outputScale).rounded()))
        let pixelHeight = max(1, Int((clamped.height * outputScale).rounded()))

        guard let colorSpace = sourceImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.scaleBy(x: outputScale, y: outputScale)
        ctx.translateBy(x: -clamped.minX, y: -clamped.minY)

        ctx.draw(sourceImage, in: canvasBounds)
        draw(annotations: annotations, in: ctx, canvasBounds: canvasBounds, mosaicImage: mosaicImage)

        guard let result = ctx.makeImage() else { return nil }
        return (result, clamped.size)
    }
}
