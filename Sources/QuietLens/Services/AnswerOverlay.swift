import AppKit
import SwiftUI

@MainActor
final class AnswerOverlay {
    private let panel: PassivePanel
    private var positioned = false
    private var positionedRegion: ScreenRegion?
    private var positionedScreenFrame: CGRect?
    private var positionedVisibleFrame: CGRect?

    init(model: QuietLensViewModel) {
        panel = PassivePanel(contentRect: CGRect(origin: .zero, size: OverlayPlacement.preferredSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.minSize = CGSize(width: 240, height: 180)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let contentView = NSHostingView(rootView: OverlayView(model: model, close: { [weak self] in self?.hide() }))
        contentView.sizingOptions = []
        panel.contentView = contentView
    }

    func show(near region: ScreenRegion?) {
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == region?.displayID
        } ?? NSScreen.main
        if let screen,
           !positioned || positionedRegion != region || positionedScreenFrame != screen.frame
            || positionedVisibleFrame != screen.visibleFrame
            || !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
            let selected = region.map {
                CGRect(x: screen.frame.minX + $0.rect.minX,
                       y: screen.frame.maxY - $0.rect.maxY,
                       width: $0.rect.width, height: $0.rect.height)
            }
            panel.setFrame(OverlayPlacement.frame(near: selected, in: screen.visibleFrame), display: true)
            positioned = true
            positionedRegion = region
            positionedScreenFrame = screen.frame
            positionedVisibleFrame = screen.visibleFrame
        }
        // Never activate the app, make a key window, or change the foreground application.
        panel.orderFrontRegardless()
    }
    func hide() { panel.orderOut(nil) }
    func resetPlacement() { positioned = false }
}

private final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct OverlayView: View {
    @ObservedObject var model: QuietLensViewModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                OverlayDragHandle()
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .help("Drag this header to move the overlay")
                if model.settings.mode == .manual {
                    if let error = model.errorMessage {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.yellow)
                            .help(error)
                            .accessibilityLabel("Refresh failed: \(error)")
                    }
                    Button(action: model.askNow) {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeating, isActive: model.isBusy)
                    }
                    .disabled(!model.canAsk)
                    .help(model.isBusy ? "Refreshing answer…" : "Refresh answer")
                    .accessibilityLabel(model.isBusy ? "Refreshing answer" : "Refresh answer")
                }
                Button(action: model.copyAnswer) { Image(systemName: "doc.on.doc") }
                    .help("Copy answer")
                Button(action: close) { Image(systemName: "xmark") }.help("Hide overlay")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            ScrollView {
                MarkdownTextView(markdown: model.answer, fontSize: 14)
            }
            if let date = model.answeredAt {
                Text(date, style: .time).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(.quaternary, lineWidth: 1) }
        .overlay {
            OverlayResizeHandles()
        }
    }
}

/// Invisible edge and corner hit areas resize the borderless panel without changing its default frame.
private struct OverlayResizeHandles: View {
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                OverlayResizeHandle(direction: .top).frame(width: max(0, geometry.size.width - 32), height: 8)
                    .offset(x: 16)
                OverlayResizeHandle(direction: .bottom).frame(width: max(0, geometry.size.width - 32), height: 8)
                    .offset(x: 16, y: max(0, geometry.size.height - 8))
                OverlayResizeHandle(direction: .left).frame(width: 8, height: max(0, geometry.size.height - 32))
                    .offset(y: 16)
                OverlayResizeHandle(direction: .right).frame(width: 8, height: max(0, geometry.size.height - 32))
                    .offset(x: max(0, geometry.size.width - 8), y: 16)
                OverlayResizeHandle(direction: .topLeft).frame(width: 16, height: 16)
                OverlayResizeHandle(direction: .topRight).frame(width: 16, height: 16)
                    .offset(x: max(0, geometry.size.width - 16))
                OverlayResizeHandle(direction: .bottomLeft).frame(width: 16, height: 16)
                    .offset(y: max(0, geometry.size.height - 16))
                OverlayResizeHandle(direction: .bottomRight).frame(width: 16, height: 16)
                    .offset(x: max(0, geometry.size.width - 16), y: max(0, geometry.size.height - 16))
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(true)
    }
}

private struct OverlayResizeHandle: NSViewRepresentable {
    let direction: ResizeDirection

    func makeNSView(context: Context) -> PanelResizeView { PanelResizeView(direction: direction) }
    func updateNSView(_ nsView: PanelResizeView, context: Context) {}
}

private enum ResizeDirection: Equatable {
    case top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight

    var resizesLeft: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var resizesRight: Bool { self == .right || self == .topRight || self == .bottomRight }
    var resizesTop: Bool { self == .top || self == .topLeft || self == .topRight }
    var resizesBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
    var accessibilityName: String {
        switch self {
        case .top: "top edge"
        case .bottom: "bottom edge"
        case .left: "left edge"
        case .right: "right edge"
        case .topLeft: "top left corner"
        case .topRight: "top right corner"
        case .bottomLeft: "bottom left corner"
        case .bottomRight: "bottom right corner"
        }
    }
}

@MainActor
private final class PanelResizeView: NSView {
    private let direction: ResizeDirection
    private var startPoint: CGPoint = .zero
    private var startFrame: CGRect = .zero

    init(direction: ResizeDirection) {
        self.direction = direction
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Resize overlay from the \(direction.accessibilityName)")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        let cursor: NSCursor = (direction == .left || direction == .right) ? .resizeLeftRight
            : (direction == .top || direction == .bottom) ? .resizeUpDown : .crosshair
        addCursorRect(bounds, cursor: cursor)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        startFrame = window.frame
        startPoint = window.convertPoint(toScreen: event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
        var frame = startFrame
        if direction.resizesLeft { frame.origin.x += delta.x; frame.size.width -= delta.x }
        if direction.resizesRight { frame.size.width += delta.x }
        if direction.resizesBottom { frame.origin.y += delta.y; frame.size.height -= delta.y }
        if direction.resizesTop { frame.size.height += delta.y }

        let minimum = CGSize(width: 240, height: 180)
        let visible = window.screen?.visibleFrame ?? startFrame
        let maximum = CGSize(width: max(minimum.width, visible.width), height: max(minimum.height, visible.height))
        let width = min(maximum.width, max(minimum.width, frame.width))
        let height = min(maximum.height, max(minimum.height, frame.height))
        if direction.resizesLeft { frame.origin.x = startFrame.maxX - width }
        frame.size.width = width
        if direction.resizesBottom { frame.origin.y = startFrame.maxY - height }
        frame.size.height = height
        window.setFrame(frame, display: true)
    }
}

private struct OverlayDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHeaderView { DragHeaderView() }
    func updateNSView(_ nsView: DragHeaderView, context: Context) {}
}

/// A native drag surface keeps movement reliable without making the passive panel key.
private final class DragHeaderView: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "QuietLens")

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        icon.contentTintColor = .systemTeal
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        addSubview(icon)
        addSubview(title)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("QuietLens. Drag to move the answer overlay.")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        icon.frame = CGRect(x: 0, y: (bounds.height - 16) / 2, width: 16, height: 16)
        title.frame = CGRect(x: 23, y: (bounds.height - 18) / 2, width: max(0, bounds.width - 23), height: 18)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        NSCursor.closedHand.set()
        window?.performDrag(with: event)
        NSCursor.openHand.set()
    }
}
