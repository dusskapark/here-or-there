import SwiftUI

// One window-local gesture. The pasteboard never receives a furniture name or project data.
struct ShelfDrag: NSViewRepresentable {
    var item: Furnishing
    var add: () -> Void
    var pick: () -> Void = {}

    func makeNSView(context: Context) -> ShelfView { ShelfView() }
    func updateNSView(_ nsView: ShelfView, context: Context) {
        nsView.item = item
        nsView.add = add
        nsView.pick = pick
    }

    final class ShelfView: NSView {
        var item: Furnishing?
        var add: (() -> Void)?
        var pick: (() -> Void)?
        private var origin = NSPoint.zero
        private var preview: NSView?
        private weak var viewport: StudioView?
        private let footprint = DropFootprint()

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {true}
        override func resetCursorRects() {addCursorRect(bounds,cursor:.openHand)}
        private func destination(_ view: NSView) -> StudioView? {
            if let canvas = view as? StudioView {return canvas}
            for child in view.subviews {
                if let target = destination(child) {return target}
            }
            return nil
        }
        override func mouseDown(with event: NSEvent) {
            origin = event.locationInWindow
            viewport = window?.contentView.flatMap(destination)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let root = window?.contentView, let item, !item.isFixed, let viewport else {return}
            let p = root.convert(event.locationInWindow,from:nil)
            if preview == nil {
                guard hypot(event.locationInWindow.x-origin.x,event.locationInWindow.y-origin.y) > 3 else {return}
                let view = NSHostingView(rootView:
                    FurnitureSummary(item:item).frame(width:204)
                        .padding(10).floatingSurface(radius:16).environment(\.colorScheme,.dark)
                )
                view.frame.size = view.fittingSize
                root.addSubview(view,positioned:.above,relativeTo:nil)
                preview = view
            }
            preview?.setFrameOrigin(NSPoint(x:p.x+12,y:p.y+12))
            if let corners = viewport.dropCorners(for:item,at:event.locationInWindow) {
                if footprint.superview !== viewport {viewport.addSubview(footprint)}
                footprint.frame = viewport.bounds
                footprint.corners = corners
                NSCursor.dragCopy.set()
            } else {
                footprint.removeFromSuperview()
                NSCursor.operationNotAllowed.set()
            }
        }
        override func mouseUp(with event: NSEvent) {
            defer {finish()}
            if preview == nil {
                guard bounds.contains(convert(event.locationInWindow,from:nil)) else {return}
                if event.clickCount == 2 {add?()} else {pick?()}
                return
            }
            guard let item, let viewport, !item.isFixed else {return}
            viewport.dropFurniture(item.id, at:event.locationInWindow)
        }
        override func cancelOperation(_ sender: Any?) {finish()}
        override func viewWillMove(toWindow newWindow: NSWindow?) {if newWindow == nil {finish()}}
        private func finish() {
            footprint.removeFromSuperview()
            if let preview {preview.removeFromSuperview();NSCursor.arrow.set()}
            preview = nil;viewport = nil
        }
    }
}

// Draw in viewport points, using the exact camera projection used by the drop.
private final class DropFootprint: NSView {
    var corners: [CGPoint] = [] {didSet {needsDisplay = true}}
    override func hitTest(_ point:NSPoint) -> NSView? {nil}
    override func draw(_ dirtyRect:NSRect) {
        guard let start = corners.first else {return}
        let path = NSBezierPath()
        path.move(to:start)
        for corner in corners.dropFirst() {path.line(to:corner)}
        path.close()
        NSColor.systemCyan.withAlphaComponent(0.26).setFill()
        path.fill()
        path.lineWidth = 2
        NSColor.systemCyan.setStroke()
        path.stroke()
    }
}
