import AppKit

protocol CaptureToolbarDelegate: AnyObject {
    func toolbarDidSelectTool(_ tool: AnnotationTool)
    func toolbarDidChangeColor(_ color: NSColor)
    func toolbarDidChangeLineWidth(_ width: CGFloat)
    func toolbarDidUndo()
    func toolbarDidPin()
    func toolbarDidSave()
    func toolbarDidCancel()
    func toolbarDidCopy()
}

final class ToolbarIconButton: NSButton {
    var isSelectedTool: Bool = false {
        didSet { updateAppearance() }
    }
    var accentTint: NSColor? = nil {
        didSet { updateAppearance() }
    }
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(symbolName: String, tooltip: String, target: AnyObject?, action: Selector?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        self.target = target
        self.action = action
        self.toolTip = tooltip
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.title = ""
        self.wantsLayer = true
        self.layer?.cornerRadius = 6

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            self.image = img.withSymbolConfiguration(cfg) ?? img
        }
        self.imagePosition = .imageOnly
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    private func updateAppearance() {
        if isSelectedTool {
            layer?.backgroundColor = NSColor(calibratedRed: 0.0, green: 0.68, blue: 1.0, alpha: 0.28).cgColor
            contentTintColor = NSColor(calibratedRed: 0.25, green: 0.80, blue: 1.0, alpha: 1.0)
        } else if isHovered {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            contentTintColor = accentTint ?? .white
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = accentTint ?? NSColor.white.withAlphaComponent(0.9)
        }
    }
}

final class ColorSwatchButton: NSButton {
    let swatchColor: NSColor
    var isSelectedSwatch: Bool = false {
        didSet { needsDisplay = true }
    }

    init(color: NSColor, target: AnyObject?, action: Selector?) {
        self.swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        self.target = target
        self.action = action
        self.isBordered = false
        self.title = ""
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        if isSelectedSwatch {
            let outerRect = CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.8)
            ctx.strokeEllipse(in: outerRect)
        }

        let innerRect = CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)
        ctx.setFillColor(swatchColor.cgColor)
        ctx.fillEllipse(in: innerRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(0.8)
        ctx.strokeEllipse(in: innerRect)
    }
}

final class WidthDotButton: NSButton {
    let strokeWidth: CGFloat
    var isSelectedWidth: Bool = false {
        didSet { needsDisplay = true }
    }

    init(strokeWidth: CGFloat, target: AnyObject?, action: Selector?) {
        self.strokeWidth = strokeWidth
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        self.target = target
        self.action = action
        self.isBordered = false
        self.title = ""
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let radius = max(2.5, min(6.5, strokeWidth + 1.2))
        let dotRect = CGRect(
            x: bounds.midX - radius,
            y: bounds.midY - radius,
            width: radius * 2,
            height: radius * 2
        )
        let color = isSelectedWidth
            ? NSColor(calibratedRed: 0.25, green: 0.80, blue: 1.0, alpha: 1.0)
            : NSColor.white.withAlphaComponent(0.75)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: dotRect)
    }
}

final class CaptureToolbarView: NSView {
    weak var delegate: CaptureToolbarDelegate?

    private let mainBar = NSVisualEffectView()
    private let optionsBar = NSVisualEffectView()

    private var toolButtons: [AnnotationTool: ToolbarIconButton] = [:]
    private var undoButton: ToolbarIconButton!
    private var colorButtons: [ColorSwatchButton] = []
    private var widthButtons: [WidthDotButton] = []

    private var selectedTool: AnnotationTool = .none
    private var selectedColor: NSColor = NSColor(calibratedRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)
    private var selectedWidth: CGFloat = 3.0

    let mainBarSize = NSSize(width: 404, height: 40)
    let optionsBarSize = NSSize(width: 244, height: 34)
    private let barSpacing: CGFloat = 6

    var currentSize: NSSize {
        if selectedTool == .none {
            return mainBarSize
        }
        return NSSize(width: mainBarSize.width, height: mainBarSize.height + optionsBarSize.height + barSpacing)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupBars()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func styleBar(_ bar: NSVisualEffectView) {
        bar.material = .hudWindow
        bar.state = .active
        bar.blendingMode = .withinWindow
        bar.appearance = NSAppearance(named: .darkAqua)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 9
        bar.layer?.masksToBounds = true
        bar.layer?.borderWidth = 0.75
        bar.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        bar.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.88).cgColor
    }

    private func setupBars() {
        styleBar(mainBar)
        styleBar(optionsBar)
        optionsBar.isHidden = true

        addSubview(mainBar)
        addSubview(optionsBar)

        // Main bar buttons
        let tools: [(AnnotationTool, String, String)] = [
            (.rect, "rectangle", "矩形"),
            (.ellipse, "circle", "椭圆"),
            (.arrow, "arrow.up.right", "箭头"),
            (.brush, "scribble.variable", "画笔"),
            (.mosaic, "square.grid.3x3.fill", "马赛克"),
            (.text, "textformat", "文字")
        ]

        var x: CGFloat = 8
        for (tool, symbol, tip) in tools {
            let btn = ToolbarIconButton(symbolName: symbol, tooltip: tip, target: self, action: #selector(toolClicked(_:)))
            btn.frame = NSRect(x: x, y: 4, width: 32, height: 32)
            btn.tag = tagForTool(tool)
            mainBar.addSubview(btn)
            toolButtons[tool] = btn
            x += 34
        }

        undoButton = ToolbarIconButton(
            symbolName: "arrow.uturn.backward",
            tooltip: "撤销 (Ctrl+Z / ⌘Z)",
            target: self,
            action: #selector(undoClicked)
        )
        undoButton.frame = NSRect(x: x, y: 4, width: 32, height: 32)
        undoButton.isEnabled = false
        undoButton.alphaValue = 0.4
        mainBar.addSubview(undoButton)
        x += 36

        // Divider
        let divider = NSView(frame: NSRect(x: x + 2, y: 10, width: 1, height: 20))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        mainBar.addSubview(divider)
        x += 9

        // Actions
        let pinBtn = ToolbarIconButton(
            symbolName: "pin.fill",
            tooltip: "贴到屏幕上 (Ctrl+T / ⌘T / F3)",
            target: self,
            action: #selector(pinClicked)
        )
        pinBtn.frame = NSRect(x: x, y: 4, width: 32, height: 32)
        mainBar.addSubview(pinBtn)
        x += 34

        let saveBtn = ToolbarIconButton(
            symbolName: "square.and.arrow.down",
            tooltip: "保存图片 (Ctrl+S / ⌘S)",
            target: self,
            action: #selector(saveClicked)
        )
        saveBtn.frame = NSRect(x: x, y: 4, width: 32, height: 32)
        mainBar.addSubview(saveBtn)
        x += 34

        let cancelBtn = ToolbarIconButton(
            symbolName: "xmark",
            tooltip: "取消 (Esc)",
            target: self,
            action: #selector(cancelClicked)
        )
        cancelBtn.frame = NSRect(x: x, y: 4, width: 32, height: 32)
        cancelBtn.accentTint = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.42, alpha: 1.0)
        mainBar.addSubview(cancelBtn)
        x += 34

        let copyBtn = ToolbarIconButton(
            symbolName: "checkmark",
            tooltip: "复制截图 (Ctrl+C / ⌘C / Enter)",
            target: self,
            action: #selector(copyClicked)
        )
        copyBtn.frame = NSRect(x: x, y: 4, width: 36, height: 32)
        copyBtn.accentTint = NSColor(calibratedRed: 0.25, green: 0.90, blue: 0.55, alpha: 1.0)
        mainBar.addSubview(copyBtn)

        // Options bar: widths + colors
        let widths: [CGFloat] = [2.0, 3.5, 6.0]
        var ox: CGFloat = 10
        for w in widths {
            let btn = WidthDotButton(strokeWidth: w, target: self, action: #selector(widthClicked(_:)))
            btn.frame = NSRect(x: ox, y: 6, width: 22, height: 22)
            btn.isSelectedWidth = (w == 3.5)
            optionsBar.addSubview(btn)
            widthButtons.append(btn)
            ox += 24
        }
        selectedWidth = 3.5

        let optDiv = NSView(frame: NSRect(x: ox + 4, y: 8, width: 1, height: 18))
        optDiv.wantsLayer = true
        optDiv.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        optionsBar.addSubview(optDiv)
        ox += 12

        let colors: [NSColor] = [
            NSColor(calibratedRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0),
            NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.0, alpha: 1.0),
            NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.35, alpha: 1.0),
            NSColor(calibratedRed: 0.0, green: 0.68, blue: 1.0, alpha: 1.0),
            NSColor.white,
            NSColor(calibratedWhite: 0.12, alpha: 1.0)
        ]

        for (index, color) in colors.enumerated() {
            let swatch = ColorSwatchButton(color: color, target: self, action: #selector(colorClicked(_:)))
            swatch.frame = NSRect(x: ox, y: 6, width: 22, height: 22)
            swatch.isSelectedSwatch = (index == 0)
            optionsBar.addSubview(swatch)
            colorButtons.append(swatch)
            ox += 24
        }

        layoutBars(optionsAbove: false)
    }

    func layoutBars(optionsAbove: Bool) {
        if selectedTool == .none {
            optionsBar.isHidden = true
            mainBar.frame = NSRect(origin: .zero, size: mainBarSize)
        } else {
            optionsBar.isHidden = false
            if optionsAbove {
                mainBar.frame = NSRect(x: 0, y: 0, width: mainBarSize.width, height: mainBarSize.height)
                optionsBar.frame = NSRect(
                    x: 0,
                    y: mainBarSize.height + barSpacing,
                    width: optionsBarSize.width,
                    height: optionsBarSize.height
                )
            } else {
                optionsBar.frame = NSRect(x: 0, y: 0, width: optionsBarSize.width, height: optionsBarSize.height)
                mainBar.frame = NSRect(
                    x: 0,
                    y: optionsBarSize.height + barSpacing,
                    width: mainBarSize.width,
                    height: mainBarSize.height
                )
            }
        }
    }

    func setActiveTool(_ tool: AnnotationTool) {
        selectedTool = tool
        for (t, btn) in toolButtons {
            btn.isSelectedTool = (t == tool)
        }
        optionsBar.isHidden = (tool == .none)
    }

    func setUndoEnabled(_ enabled: Bool) {
        undoButton.isEnabled = enabled
        undoButton.alphaValue = enabled ? 1.0 : 0.38
    }

    private func tagForTool(_ tool: AnnotationTool) -> Int {
        switch tool {
        case .none: return 0
        case .rect: return 1
        case .ellipse: return 2
        case .arrow: return 3
        case .brush: return 4
        case .mosaic: return 5
        case .text: return 6
        }
    }

    private func toolForTag(_ tag: Int) -> AnnotationTool {
        switch tag {
        case 1: return .rect
        case 2: return .ellipse
        case 3: return .arrow
        case 4: return .brush
        case 5: return .mosaic
        case 6: return .text
        default: return .none
        }
    }

    @objc private func toolClicked(_ sender: NSButton) {
        let clicked = toolForTag(sender.tag)
        let newTool: AnnotationTool = (selectedTool == clicked) ? .none : clicked
        setActiveTool(newTool)
        delegate?.toolbarDidSelectTool(newTool)
    }

    @objc private func colorClicked(_ sender: ColorSwatchButton) {
        selectedColor = sender.swatchColor
        for btn in colorButtons {
            btn.isSelectedSwatch = (btn === sender)
        }
        delegate?.toolbarDidChangeColor(selectedColor)
    }

    @objc private func widthClicked(_ sender: WidthDotButton) {
        selectedWidth = sender.strokeWidth
        for btn in widthButtons {
            btn.isSelectedWidth = (btn === sender)
        }
        delegate?.toolbarDidChangeLineWidth(selectedWidth)
    }

    @objc private func undoClicked() { delegate?.toolbarDidUndo() }
    @objc private func pinClicked() { delegate?.toolbarDidPin() }
    @objc private func saveClicked() { delegate?.toolbarDidSave() }
    @objc private func cancelClicked() { delegate?.toolbarDidCancel() }
    @objc private func copyClicked() { delegate?.toolbarDidCopy() }
}
