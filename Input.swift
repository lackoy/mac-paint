import SwiftUI
import AppKit

// Space-to-draw: while Space is held, moving the pointer draws as if the mouse button were down.
// Absolute mode: one finger on the trackpad points at the matching spot of the canvas (trackpad ↔ canvas 1:1),
// like a drawing tablet. Clicks and Space-drawing then use the finger position instead of the cursor.

extension Model {
    /// Where input lands: the finger position in absolute mode, else `loc` (canvas view coordinates).
    func pointer(_ loc: CGPoint) -> CGPoint {
        absoluteMode ? (touchPoint ?? loc) : loc
    }

    func beginHoverDraw(at s: CGPoint?) {
        guard !hoverDrawing else { return }
        hoverDrawing = true
        hoverStart = s.map(toWorld)
        hoverLast = hoverStart
    }

    func hoverDraw(to s: CGPoint) {
        guard hoverDrawing else { return }
        let p = toWorld(s)
        let start = hoverStart ?? p
        hoverStart = start
        hoverLast = p
        dragChanged(start: start, loc: p)
    }

    /// Ends the current stroke but keeps Space-drawing on (finger lifted in absolute mode).
    func liftHoverDraw() {
        if hoverStart != nil, let last = hoverLast { dragEnded(loc: last) }
        hoverStart = nil
        hoverLast = nil
    }

    func endHoverDraw() {
        guard hoverDrawing else { return }
        liftHoverDraw()
        hoverDrawing = false
    }
}

/// Canvas-view point for a window location, or nil when it is outside the canvas.
@MainActor
func canvasPoint(_ windowLoc: NSPoint, in window: NSWindow, _ m: Model) -> CGPoint? {
    guard let content = window.contentView else { return nil }
    var p = content.convert(windowLoc, from: nil)
    if !content.isFlipped { p.y = content.bounds.height - p.y }
    let s = CGPoint(x: p.x - m.canvasFrame.minX, y: p.y - m.canvasFrame.minY)
    guard s.x >= 0, s.y >= 0, s.x <= m.canvasSize.width, s.y <= m.canvasSize.height else { return nil }
    return s
}

private var drawInputMonitor: Any?

@MainActor
func installDrawInputMonitor(_ m: Model) {
    guard drawInputMonitor == nil else { return }
    drawInputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .mouseMoved, .gesture]) { e in
        guard let window = e.window, window == NSApp.mainWindow, window.attachedSheet == nil else { return e }
        switch e.type {
        case .keyDown, .keyUp:
            guard e.keyCode == 49,  // Space
                  e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  !(window.firstResponder is NSText) else { return e }
            if e.type == .keyUp {
                m.endHoverDraw()
            } else if !e.isARepeat {
                window.acceptsMouseMovedEvents = true
                m.beginHoverDraw(at: m.absoluteMode
                                 ? m.touchPoint
                                 : canvasPoint(window.mouseLocationOutsideOfEventStream, in: window, m))
            }
            return nil
        case .mouseMoved:
            if m.hoverDrawing, !m.absoluteMode, let s = canvasPoint(e.locationInWindow, in: window, m) {
                m.hoverDraw(to: s)
            }
            return e
        default:
            guard m.absoluteMode else { return e }
            let touches = e.touches(matching: .touching, in: nil)
            if touches.count == 1, let n = touches.first?.normalizedPosition {
                // Trackpad origin is bottom-left; the canvas view's is top-left.
                let s = CGPoint(x: n.x * m.canvasSize.width, y: (1 - n.y) * m.canvasSize.height)
                m.touchPoint = s
                if m.hoverDrawing { m.hoverDraw(to: s) }
            } else {
                // No finger, or a two-finger scroll/pinch: stop pointing.
                if m.touchPoint != nil { m.touchPoint = nil }
                if m.hoverDrawing { m.liftHoverDraw() }
            }
            return e
        }
    }
}
