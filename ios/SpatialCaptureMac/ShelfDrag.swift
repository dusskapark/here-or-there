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
            pick?()
            origin = event.locationInWindow
            viewport = window?.contentView.flatMap(destination)
            if event.clickCount == 2 {add?()}
        }
        override func mouseDragged(with event: NSEvent) {
            guard let root = window?.contentView, let item, viewport != nil else {return}
            let p = root.convert(event.locationInWindow,from:nil)
            if preview == nil {
                guard hypot(event.locationInWindow.x-origin.x,event.locationInWindow.y-origin.y) > 3 else {return}
                let view = NSHostingView(rootView:
                    HStack {
                        FurnitureThumbnail(item:item).frame(width:56,height:42)
                        VStack(alignment:.leading,spacing:3) {
                            Text(item.title).font(.body.bold()).lineLimit(1)
                            Text(item.dimensions).font(.caption)
                        }
                    }.padding(10).floatingSurface(radius:16).environment(\.colorScheme,.dark)
                )
                view.frame.size = view.fittingSize
                root.addSubview(view,positioned:.above,relativeTo:nil)
                preview = view
            }
            preview?.setFrameOrigin(NSPoint(x:p.x+12,y:p.y+12))
            NSCursor.closedHand.set()
        }
        override func mouseUp(with event: NSEvent) {
            defer {finish()}
            guard preview != nil, let item else {return}
            viewport?.dropFurniture(item.id, at:event.locationInWindow)
        }
        override func cancelOperation(_ sender: Any?) {finish()}
        override func viewWillMove(toWindow newWindow: NSWindow?) {if newWindow == nil {finish()}}
        private func finish() {
            if let preview {preview.removeFromSuperview();NSCursor.arrow.set()}
            preview = nil;viewport = nil
        }
    }
}
