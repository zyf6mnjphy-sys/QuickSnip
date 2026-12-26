import AppKit
import Carbon
import UniformTypeIdentifiers

@MainActor
protocol CaptureOverlayDelegate: AnyObject {
    func overlayDidBecomeActive(_ window: CaptureOverlayWindow)
    func overlayDidRequestClose()
    func overlayDidCopyImage(_ cgImage: CGImage, logicalSize: CGSize)
    func overlayDidCopyColorHex(_ hex: String)
    func overlayDidRequestSave(_ cgImage: CGImage, logicalSize: CGSize)
    func overlayDidRequestPin(_ cgImage: CGImage, logicalSize: CGSize, screenRect: NSRect)
}

final class CaptureOverlayWindow: NSWindow {
    let capturedScreen: CapturedScreen
    let overlayView: CaptureOverlayView

    init(capturedScreen: CapturedScreen, delegate: CaptureOverlayDelegate) {
        self.capturedScreen = capturedScreen
        self.overlayView = CaptureOverlayView(capturedScreen: capturedScreen)
        self.overlayView.delegate = delegate

        super.init(
            contentRect: capturedScreen.screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        self.overlayView.parentOverlayWindow = self
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        self.isOpaque = true
        self.hasShadow = false
        self.backgroundColor = .black
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.contentView = overlayView
        self.setFrame(capturedScreen.screen.frame, display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if overlayView.handleKeyEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !overlayView.handleKeyEvent(event) {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        overlayView.handleEscapeKey()
    }
}

final class CaptureOverlayView: NSView, CaptureToolbarDelegate, NSTextFieldDelegate {
    weak var delegate: CaptureOverlayDelegate?
    weak var parentOverlayWindow: CaptureOverlayWindow?

    private let captured: CapturedScreen
    private lazy var bitmapRep: NSBitmapImageRep = NSBitmapImageRep(cgImage: captured.image)
    private lazy var mosaicImage: CGImage? = AnnotationRenderer.makePixelatedImage(
        from: captured.image,
        scaleFactor: captured.scaleFactor
    )

    private enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    private enum InteractionMode {
        case idle
        case selecting(origin: CGPoint)
        case moving(startPoint: CGPoint, initialRect: CGRect)
        case resizing(handle: ResizeHandle, initialRect: CGRect)
        case drawingAnnotation
    }

    private var mode: InteractionMode = .idle
    private var selectionRect: CGRect?
    private var mouseLocation: CGPoint = .zero
    private var isMouseInside = false
    private var trackingArea: NSTrackingArea?

    private var activeTool: AnnotationTool = .none
    private var activeColor: NSColor = NSColor(calibratedRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)
    private var activeLineWidth: CGFloat = 3.5
    private var annotations: [AnnotationItem] = []
    private var draftAnnotation: AnnotationItem?

    private let toolbar = CaptureToolbarView(frame: .zero)
    private var activeTextField: NSTextField?
    private var textAnchorPoint: CGPoint = .zero

    private let accentColor = NSColor(calibratedRed: 0.0, green: 0.68, blue: 1.0, alpha: 1.0)
    private let handleSize: CGFloat = 8.0

    init(capturedScreen: CapturedScreen) {
        self.captured = capturedScreen
        super.init(frame: NSRect(origin: .zero, size: capturedScreen.screen.frame.size))
        self.wantsLayer = false
        toolbar.delegate = self
        toolbar.isHidden = true
        addSubview(toolbar)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let win = window {
            let screenMouse = NSEvent.mouseLocation
            if win.frame.contains(screenMouse) {
                let winPt = win.convertPoint(fromScreen: screenMouse)
                mouseLocation = convert(winPt, from: nil)
                isMouseInside = true
                needsDisplay = true
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Keyboard Handling (IME-independent keyCodes, supports Ctrl+C & Cmd+C)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleKeyEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !handleKeyEvent(event) {
            super.keyDown(with: event)
        }
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let keyCode = Int(event.keyCode)
        let mods = event.modifierFlags.intersection([.control, .command, .option, .shift])

        // If typing in inline text field, only intercept Escape and Cmd/Ctrl+Return
        if let textField = activeTextField, window?.firstResponder === textField.currentEditor() {
            if keyCode == kVK_Escape {
                cancelTextInput()
                return true
            }
            return false
        }

        if keyCode == kVK_Escape {
            handleEscapeKey()
            return true
        }

        // Ctrl+C or Cmd+C -> Copy screenshot!
        if keyCode == kVK_ANSI_C && (mods == .control || mods == .command) {
            if selectionRect != nil {
                performCopy()
            } else {
                copyColorUnderCursor()
            }
            return true
        }

        // Plain C before selection -> Copy HEX color under cursor (Snipaste style!)
        if keyCode == kVK_ANSI_C && mods.isEmpty && selectionRect == nil {
            copyColorUnderCursor()
            return true
        }

        // Enter / Return -> Copy screenshot
        if (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) && mods.isEmpty {
            if selectionRect != nil {
                performCopy()
                return true
            }
        }

        // Ctrl+S or Cmd+S -> Save
        if keyCode == kVK_ANSI_S && (mods == .control || mods == .command) {
            if selectionRect != nil {
                performSave()
                return true
            }
        }

        // Ctrl+T or Cmd+T or F3 -> Pin to screen
        if (keyCode == kVK_ANSI_T && (mods == .control || mods == .command)) || (keyCode == kVK_F3 && mods.isEmpty) {
            if selectionRect != nil {
                performPin()
                return true
            }
        }

        // Ctrl+Z or Cmd+Z -> Undo annotation
        if keyCode == kVK_ANSI_Z && (mods == .control || mods == .command) {
            toolbarDidUndo()
            return true
        }

        // Arrow keys -> Nudge selection 1pt (Shift = 10pt)
        if let rect = selectionRect, (mods.isEmpty || mods == .shift) {
            let step: CGFloat = mods.contains(.shift) ? 10.0 : 1.0
            var moved = rect
            switch keyCode {
            case kVK_LeftArrow: moved.origin.x -= step
            case kVK_RightArrow: moved.origin.x += step
            case kVK_UpArrow: moved.origin.y += step
            case kVK_DownArrow: moved.origin.y -= step
            default: return false
            }
            moved = clampRectInsideBounds(moved)
            selectionRect = moved
            updateToolbarPosition()
            needsDisplay = true
            return true
        }

        return false
    }

    func handleEscapeKey() {
        if activeTextField != nil {
            cancelTextInput()
            return
        }
        delegate?.overlayDidRequestClose()
    }

    // MARK: - Mouse Events

    override func mouseEntered(with event: NSEvent) {
        isMouseInside = true
        mouseLocation = convert(event.locationInWindow, from: nil)
        updateCursor(at: mouseLocation)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        isMouseInside = true
        mouseLocation = convert(event.locationInWindow, from: nil)
        updateCursor(at: mouseLocation)
        if selectionRect == nil {
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let win = parentOverlayWindow {
            delegate?.overlayDidBecomeActive(win)
        }
        window?.makeFirstResponder(self)

        let pt = convert(event.locationInWindow, from: nil)
        mouseLocation = pt

        // If clicking toolbar, let toolbar handle it
        if !toolbar.isHidden && toolbar.frame.contains(pt) {
            return
        }

        // Commit inline text field if clicking outside it
        if activeTextField != nil {
            commitTextInput()
            return
        }

        // Double click inside selection copies immediately
        if event.clickCount == 2, activeTool == .none, let rect = selectionRect, rect.contains(pt) {
            performCopy()
            return
        }

        // If annotation tool is active and selection exists
        if activeTool != .none, let rect = selectionRect {
            let clampedPt = clampPoint(pt, to: rect)
            if activeTool == .text {
                beginTextInput(at: clampedPt)
                return
            }
            mode = .drawingAnnotation
            var item = AnnotationItem(
                tool: activeTool,
                color: activeColor,
                lineWidth: activeLineWidth,
                startPoint: clampedPt,
                endPoint: clampedPt,
                points: [clampedPt]
            )
            if activeTool == .mosaic {
                _ = mosaicImage // trigger lazy creation
            }
            item.fontSize = 18
            draftAnnotation = item
            needsDisplay = true
            return
        }

        // Check resize handles first
        if let rect = selectionRect, let handle = hitTestHandle(at: pt, for: rect) {
            mode = .resizing(handle: handle, initialRect: rect)
            toolbar.isHidden = true
            return
        }

        // Check dragging inside existing selection to move
        if let rect = selectionRect, rect.contains(pt) {
            mode = .moving(startPoint: pt, initialRect: rect)
            toolbar.isHidden = true
            NSCursor.closedHand.set()
            return
        }

        // Start a brand new selection
        annotations.removeAll()
        toolbar.setUndoEnabled(false)
        activeTool = .none
        toolbar.setActiveTool(.none)
        toolbar.isHidden = true
        selectionRect = CGRect(origin: pt, size: .zero)
        mode = .selecting(origin: pt)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = clampPoint(convert(event.locationInWindow, from: nil), to: bounds)
        mouseLocation = pt

        switch mode {
        case .idle:
            break

        case .selecting(let origin):
            selectionRect = AnnotationRenderer.normalizedRect(from: origin, to: pt)
            needsDisplay = true

        case .moving(let startPoint, let initialRect):
            let dx = pt.x - startPoint.x
            let dy = pt.y - startPoint.y
            var moved = initialRect.offsetBy(dx: dx, dy: dy)
            moved = clampRectInsideBounds(moved)
            selectionRect = moved
            needsDisplay = true

        case .resizing(let handle, let initialRect):
            selectionRect = resizedRect(initialRect, handle: handle, to: pt)
            needsDisplay = true

        case .drawingAnnotation:
            guard var draft = draftAnnotation, let rect = selectionRect else { return }
            let clamped = clampPoint(pt, to: rect)
            draft.endPoint = clamped
            if draft.tool == .brush || draft.tool == .mosaic {
                draft.points.append(clamped)
            }
            draftAnnotation = draft
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch mode {
        case .idle:
            break

        case .selecting:
            if let rect = selectionRect, rect.width >= 3, rect.height >= 3 {
                selectionRect = rect.integral
                updateToolbarPosition()
                toolbar.isHidden = false
            } else {
                selectionRect = nil
                toolbar.isHidden = true
            }

        case .moving, .resizing:
            if let rect = selectionRect {
                selectionRect = rect.integral
                updateToolbarPosition()
                toolbar.isHidden = false
            }

        case .drawingAnnotation:
            if let draft = draftAnnotation {
                let valid: Bool
                switch draft.tool {
                case .brush, .mosaic:
                    valid = draft.points.count >= 2
                case .rect, .ellipse, .arrow:
                    valid = hypot(draft.endPoint.x - draft.startPoint.x, draft.endPoint.y - draft.startPoint.y) >= 3
                default:
                    valid = false
                }
                if valid {
                    annotations.append(draft)
                    toolbar.setUndoEnabled(true)
                }
            }
            draftAnnotation = nil
        }

        mode = .idle
        updateCursor(at: mouseLocation)
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        if activeTextField != nil {
            cancelTextInput()
            return
        }
        if activeTool != .none {
            activeTool = .none
            toolbar.setActiveTool(.none)
            updateToolbarPosition()
            updateCursor(at: mouseLocation)
            needsDisplay = true
            return
        }
        if selectionRect != nil {
            selectionRect = nil
            annotations.removeAll()
            draftAnnotation = nil
            toolbar.setUndoEnabled(false)
            toolbar.isHidden = true
            updateCursor(at: mouseLocation)
            needsDisplay = true
            return
        }
        delegate?.overlayDidRequestClose()
    }

    // MARK: - Inline Text Annotation

    private func beginTextInput(at point: CGPoint) {
        commitTextInput()
        textAnchorPoint = point

        let fontSize = max(14, activeLineWidth * 4.5 + 6)
        let field = NSTextField(frame: NSRect(x: point.x, y: point.y - 4, width: 220, height: fontSize + 12))
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = activeColor
        field.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        field.drawsBackground = true
        field.isBordered = true
        field.focusRingType = .none
        field.placeholderString = "输入文字，回车确认"
        field.delegate = self
        addSubview(field)
        activeTextField = field
        window?.makeFirstResponder(field)
    }

    private func commitTextInput() {
        guard let field = activeTextField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let fontSize = field.font?.pointSize ?? 18
        let origin = CGPoint(x: field.frame.minX + 3, y: field.frame.minY + 3)

        field.removeFromSuperview()
        activeTextField = nil
        window?.makeFirstResponder(self)

        if !text.isEmpty {
            var item = AnnotationItem(
                tool: .text,
                color: activeColor,
                lineWidth: activeLineWidth,
                startPoint: origin,
                endPoint: origin
            )
            item.text = text
            item.fontSize = fontSize
            annotations.append(item)
            toolbar.setUndoEnabled(true)
            needsDisplay = true
        }
    }

    private func cancelTextInput() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        window?.makeFirstResponder(self)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertNewline(_:)) {
            commitTextInput()
            return true
        }
        if commandSelector == #selector(cancelOperation(_:)) {
            cancelTextInput()
            return true
        }
        return false
    }

    // MARK: - Toolbar Delegate

    func toolbarDidSelectTool(_ tool: AnnotationTool) {
        commitTextInput()
        activeTool = tool
        updateToolbarPosition()
        updateCursor(at: mouseLocation)
        window?.makeFirstResponder(self)
    }

    func toolbarDidChangeColor(_ color: NSColor) {
        activeColor = color
        activeTextField?.textColor = color
        window?.makeFirstResponder(self)
    }

    func toolbarDidChangeLineWidth(_ width: CGFloat) {
        activeLineWidth = width
        window?.makeFirstResponder(self)
    }

    func toolbarDidUndo() {
        commitTextInput()
        guard !annotations.isEmpty else { return }
        annotations.removeLast()
        toolbar.setUndoEnabled(!annotations.isEmpty)
        needsDisplay = true
    }

    func toolbarDidPin() { performPin() }
    func toolbarDidSave() { performSave() }
    func toolbarDidCancel() { delegate?.overlayDidRequestClose() }
    func toolbarDidCopy() { performCopy() }

    // MARK: - Actions

    private func renderCurrentSelection() -> (cgImage: CGImage, logicalSize: CGSize, rect: CGRect)? {
        commitTextInput()
        guard let rect = selectionRect, rect.width >= 1, rect.height >= 1 else { return nil }
        guard let rendered = AnnotationRenderer.renderCroppedImage(
            sourceImage: captured.image,
            canvasBounds: bounds,
            selectionRect: rect,
            annotations: annotations,
            mosaicImage: annotations.contains(where: { $0.tool == .mosaic }) ? mosaicImage : nil,
            screenScale: captured.scaleFactor,
            highDPI: AppSettings.shared.highDPIOutput
        ) else {
            return nil
        }
        return (rendered.cgImage, rendered.logicalSize, rect)
    }

    private func performCopy() {
        guard let result = renderCurrentSelection() else { return }
        delegate?.overlayDidCopyImage(result.cgImage, logicalSize: result.logicalSize)
    }

    private func performSave() {
        guard let result = renderCurrentSelection() else { return }
        delegate?.overlayDidRequestSave(result.cgImage, logicalSize: result.logicalSize)
    }

    private func performPin() {
        guard let result = renderCurrentSelection(), let win = window else { return }
        let screenRect = win.convertToScreen(result.rect)
        delegate?.overlayDidRequestPin(result.cgImage, logicalSize: result.logicalSize, screenRect: screenRect)
    }

    private func copyColorUnderCursor() {
        let (_, hex) = samplePixelColor(at: mouseLocation)
        delegate?.overlayDidCopyColorHex(hex)
    }

    // MARK: - Geometry Helpers

    private func clampPoint(_ pt: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: max(rect.minX, min(rect.maxX, pt.x)),
            y: max(rect.minY, min(rect.maxY, pt.y))
        )
    }

    private func clampRectInsideBounds(_ rect: CGRect) -> CGRect {
        var r = rect
        r.origin.x = max(bounds.minX, min(bounds.maxX - r.width, r.origin.x))
        r.origin.y = max(bounds.minY, min(bounds.maxY - r.height, r.origin.y))
        return r
    }

    private func handleCenter(_ handle: ResizeHandle, for rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft:     return CGPoint(x: rect.minX, y: rect.maxY)
        case .top:         return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight:    return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.minY)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    private func hitTestHandle(at pt: CGPoint, for rect: CGRect) -> ResizeHandle? {
        let hitRadius: CGFloat = 8.0
        for handle in ResizeHandle.allCases {
            let center = handleCenter(handle, for: rect)
            if abs(pt.x - center.x) <= hitRadius && abs(pt.y - center.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func resizedRect(_ initial: CGRect, handle: ResizeHandle, to pt: CGPoint) -> CGRect {
        var minX = initial.minX
        var maxX = initial.maxX
        var minY = initial.minY
        var maxY = initial.maxY

        switch handle {
        case .topLeft:     minX = pt.x; maxY = pt.y
        case .top:         maxY = pt.y
        case .topRight:    maxX = pt.x; maxY = pt.y
        case .right:       maxX = pt.x
        case .bottomRight: maxX = pt.x; minY = pt.y
        case .bottom:      minY = pt.y
        case .bottomLeft:  minX = pt.x; minY = pt.y
        case .left:        minX = pt.x
        }

        let x1 = min(minX, maxX)
        let x2 = max(minX, maxX)
        let y1 = min(minY, maxY)
        let y2 = max(minY, maxY)
        return CGRect(x: x1, y: y1, width: max(4, x2 - x1), height: max(4, y2 - y1))
    }

    private func updateCursor(at pt: CGPoint) {
        if !toolbar.isHidden && toolbar.frame.contains(pt) {
            NSCursor.arrow.set()
            return
        }
        if activeTool != .none {
            if activeTool == .text {
                NSCursor.iBeam.set()
            } else {
                NSCursor.crosshair.set()
            }
            return
        }
        if let rect = selectionRect {
            if let handle = hitTestHandle(at: pt, for: rect) {
                switch handle {
                case .left, .right: NSCursor.resizeLeftRight.set()
                case .top, .bottom: NSCursor.resizeUpDown.set()
                default: NSCursor.crosshair.set()
                }
                return
            }
            if rect.contains(pt) {
                NSCursor.openHand.set()
                return
            }
        }
        NSCursor.crosshair.set()
    }

    private func updateToolbarPosition() {
        guard let rect = selectionRect else {
            toolbar.isHidden = true
            return
        }

        let size = toolbar.currentSize
        let margin: CGFloat = 10.0

        var x = rect.maxX - size.width
        x = max(margin, min(bounds.width - size.width - margin, x))

        let belowY = rect.minY - size.height - margin
        let aboveY = rect.maxY + margin

        let y: CGFloat
        let optionsAbove: Bool
        if belowY >= margin {
            y = belowY
            optionsAbove = false
        } else if aboveY + size.height <= bounds.height - margin {
            y = aboveY
            optionsAbove = true
        } else {
            // Place inside bottom-right of selection
            y = max(margin, rect.minY + margin)
            optionsAbove = true
        }

        toolbar.frame = NSRect(origin: CGPoint(x: x, y: y), size: size)
        toolbar.layoutBars(optionsAbove: optionsAbove)
    }

    // MARK: - Pixel Sampling

    private func samplePixelColor(at viewPoint: CGPoint) -> (NSColor, String) {
        let scale = captured.scaleFactor
        let px = max(0, min(bitmapRep.pixelsWide - 1, Int((viewPoint.x * scale).rounded())))
        let py = max(0, min(bitmapRep.pixelsHigh - 1, bitmapRep.pixelsHigh - 1 - Int((viewPoint.y * scale).rounded())))

        guard let raw = bitmapRep.colorAt(x: px, y: py),
              let rgb = raw.usingColorSpace(.sRGB) else {
            return (.black, "#000000")
        }

        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        let hex = String(format: "#%02X%02X%02X", r, g, b)
        return (rgb, hex)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen screen image
        ctx.draw(captured.image, in: bounds)

        // 2. Dim mask outside selection
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        if let rect = selectionRect, rect.width > 0, rect.height > 0 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(rect)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        // 3. Annotations clipped to selection
        if let rect = selectionRect, rect.width > 0, rect.height > 0 {
            ctx.saveGState()
            ctx.clip(to: rect)
            let needMosaic = annotations.contains(where: { $0.tool == .mosaic }) || draftAnnotation?.tool == .mosaic
            let mImg = needMosaic ? mosaicImage : nil
            AnnotationRenderer.draw(annotations: annotations, in: ctx, canvasBounds: bounds, mosaicImage: mImg)
            if let draft = draftAnnotation {
                AnnotationRenderer.draw(item: draft, in: ctx, canvasBounds: bounds, mosaicImage: mImg)
            }
            ctx.restoreGState()

            // 4. Selection border & resize handles
            ctx.saveGState()
            ctx.setStrokeColor(accentColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(rect.insetBy(dx: -0.75, dy: -0.75))

            if activeTool == .none {
                for handle in ResizeHandle.allCases {
                    let c = handleCenter(handle, for: rect)
                    let hRect = CGRect(
                        x: c.x - handleSize / 2,
                        y: c.y - handleSize / 2,
                        width: handleSize,
                        height: handleSize
                    )
                    ctx.setFillColor(NSColor.white.cgColor)
                    ctx.fillEllipse(in: hRect)
                    ctx.setStrokeColor(accentColor.cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.strokeEllipse(in: hRect)
                }
            }
            ctx.restoreGState()

            // 5. Size pill badge above selection
            drawSizeBadge(for: rect, in: ctx)
        }

        // 6. Magnifier Loupe (shown when selecting or hovering before selection)
        let shouldShowLoupe: Bool
        switch mode {
        case .idle:
            shouldShowLoupe = (selectionRect == nil) && isMouseInside && AppSettings.shared.showMagnifier
        case .selecting, .resizing:
            shouldShowLoupe = AppSettings.shared.showMagnifier
        case .moving, .drawingAnnotation:
            shouldShowLoupe = false
        }

        if shouldShowLoupe {
            drawMagnifier(at: mouseLocation, in: ctx)
        }

        // 7. Subtle top hint pill before selection starts
        if selectionRect == nil && isMouseInside {
            drawTopHintPill(in: ctx)
        }
    }

    private func drawTopHintPill(in ctx: CGContext) {
        let text = "拖动框选区域 · 按 C 复制色值 · Esc / 右键取消"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        let nsStr = text as NSString
        let textSize = nsStr.size(withAttributes: attrs)
        let pillW = textSize.width + 26
        let pillH: CGFloat = 30
        let pillRect = CGRect(
            x: (bounds.width - pillW) / 2,
            y: bounds.height - pillH - 44,
            width: pillW,
            height: pillH
        )

        ctx.saveGState()
        let path = CGPath(roundedRect: pillRect, cornerWidth: 15, cornerHeight: 15, transform: nil)
        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.80).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.8)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        nsStr.draw(
            at: CGPoint(x: pillRect.minX + 13, y: pillRect.minY + (pillH - textSize.height) / 2),
            withAttributes: attrs
        )
    }

    private func drawSizeBadge(for rect: CGRect, in ctx: CGContext) {
        let scale = AppSettings.shared.highDPIOutput ? captured.scaleFactor : 1.0
        let pw = Int((rect.width * scale).rounded())
        let ph = Int((rect.height * scale).rounded())
        let text = "\(pw) × \(ph)  |  Ctrl+C 复制"

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let nsStr = text as NSString
        let textSize = nsStr.size(withAttributes: attrs)
        let pillWidth = textSize.width + 16
        let pillHeight: CGFloat = 24

        var x = rect.minX
        if x + pillWidth > bounds.width - 8 {
            x = bounds.width - pillWidth - 8
        }
        x = max(8, x)

        var y = rect.maxY + 8
        if y + pillHeight > bounds.height - 8 {
            y = rect.maxY - pillHeight - 8
        }

        let pillRect = CGRect(x: x, y: y, width: pillWidth, height: pillHeight)
        let path = CGPath(roundedRect: pillRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.85).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()

        nsStr.draw(
            at: CGPoint(x: pillRect.minX + 8, y: pillRect.minY + (pillHeight - textSize.height) / 2),
            withAttributes: attrs
        )
    }

    private func drawMagnifier(at pt: CGPoint, in ctx: CGContext) {
        let loupeW: CGFloat = 143
        let zoomH: CGFloat = 117
        let infoH: CGFloat = 46
        let totalH = zoomH + infoH
        let offset: CGFloat = 20

        var originX = pt.x + offset
        var originY = pt.y - totalH - offset

        if originX + loupeW > bounds.width - 8 {
            originX = pt.x - loupeW - offset
        }
        if originY < 8 {
            originY = pt.y + offset
        }

        let cardRect = CGRect(x: originX, y: originY, width: loupeW, height: totalH)
        let zoomRect = CGRect(x: originX, y: originY + infoH, width: loupeW, height: zoomH)
        let infoRect = CGRect(x: originX, y: originY, width: loupeW, height: infoH)

        ctx.saveGState()
        let clipPath = CGPath(roundedRect: cardRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        // Background
        ctx.setFillColor(NSColor(calibratedWhite: 0.10, alpha: 0.94).cgColor)
        ctx.fill(cardRect)

        // Zoomed pixel grid (13x11 pixels)
        let scale = captured.scaleFactor
        let sampleCols = 13
        let sampleRows = 11
        let centerPX = Int((pt.x * scale).rounded())
        let centerPY = captured.image.height - 1 - Int((pt.y * scale).rounded())

        let cropX = centerPX - sampleCols / 2
        let cropY = centerPY - sampleRows / 2
        let cropRect = CGRect(x: cropX, y: cropY, width: sampleCols, height: sampleRows)

        if let cropped = captured.image.cropping(to: cropRect) {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.draw(cropped, in: zoomRect)
            ctx.restoreGState()
        }

        // Crosshair inside zoom box
        let cellW = zoomRect.width / CGFloat(sampleCols)
        let cellH = zoomRect.height / CGFloat(sampleRows)
        let centerCell = CGRect(
            x: zoomRect.minX + CGFloat(sampleCols / 2) * cellW,
            y: zoomRect.minY + CGFloat(sampleRows / 2) * cellH,
            width: cellW,
            height: cellH
        )

        ctx.setStrokeColor(accentColor.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(1.0)
        // Horizontal and vertical guide lines
        ctx.move(to: CGPoint(x: zoomRect.minX, y: centerCell.midY))
        ctx.addLine(to: CGPoint(x: centerCell.minX, y: centerCell.midY))
        ctx.move(to: CGPoint(x: centerCell.maxX, y: centerCell.midY))
        ctx.addLine(to: CGPoint(x: zoomRect.maxX, y: centerCell.midY))
        ctx.move(to: CGPoint(x: centerCell.midX, y: zoomRect.minY))
        ctx.addLine(to: CGPoint(x: centerCell.midX, y: centerCell.minY))
        ctx.move(to: CGPoint(x: centerCell.midX, y: centerCell.maxY))
        ctx.addLine(to: CGPoint(x: centerCell.midX, y: zoomRect.maxY))
        ctx.strokePath()

        ctx.setStrokeColor(accentColor.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(centerCell)

        // Info text: coordinates & HEX color
        let (color, hex) = samplePixelColor(at: pt)
        let coordStr = String(format: "POS: %d, %d", Int(pt.x.rounded()), Int((bounds.height - pt.y).rounded()))
        let smallAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        (coordStr as NSString).draw(at: CGPoint(x: infoRect.minX + 8, y: infoRect.minY + 25), withAttributes: smallAttrs)

        // Color swatch + HEX
        let swatchRect = CGRect(x: infoRect.minX + 8, y: infoRect.minY + 8, width: 11, height: 11)
        ctx.setFillColor(color.cgColor)
        ctx.fill(swatchRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(0.8)
        ctx.stroke(swatchRect)

        let hexStr = "\(hex) (C)"
        (hexStr as NSString).draw(at: CGPoint(x: infoRect.minX + 24, y: infoRect.minY + 7), withAttributes: smallAttrs)

        ctx.restoreGState()

        // Outer border
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(clipPath)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
