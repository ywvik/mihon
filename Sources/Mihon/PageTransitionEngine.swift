import AppKit
import QuartzCore

enum PageTransitionMath {
    static func easeOut(_ t: CGFloat) -> CGFloat {
        let clamped = min(max(0, t), 1)
        let inv = 1 - clamped
        return 1 - inv * inv * inv
    }

    static func rubberBand(_ distance: CGFloat, dimension: CGFloat) -> CGFloat {
        let limit = max(1, dimension * 0.18)
        let magnitude = abs(distance)
        let damped = (magnitude * 0.32 * limit) / (magnitude * 0.32 + limit)
        return distance < 0 ? -damped : damped
    }

    /// Computes axis sign for `.basic` and cube motions: `-1` leaves left/up, `+1` leaves right/down.
    static func motionSign(forward: Bool, layout: SeriesLayout) -> CGFloat {
        if layout.layout == .vertical { return forward ? -1 : 1 }
        if layout.reversed { return forward ? 1 : -1 }
        return forward ? -1 : 1
    }

    static func apply(animation: PageTransitionAnimation,
                      outgoing: CALayer,
                      incoming: CALayer,
                      backdrop: CALayer,
                      background: NSColor,
                      size: CGSize,
                      progress rawProgress: CGFloat,
                      forward: Bool,
                      layout: SeriesLayout) {
        let p = min(max(0, rawProgress), 1)
        let w = max(1, size.width)
        let h = max(1, size.height)
        let vertical = layout.layout == .vertical
        let sign = motionSign(forward: forward, layout: layout)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Reset shared layer properties before applying animation-specific state.
        for layer in [outgoing, incoming] {
            layer.transform = CATransform3DIdentity
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.frame = CGRect(origin: .zero, size: size)
            layer.opacity = 1
            layer.zPosition = 0
            layer.shadowOpacity = 0
            layer.isHidden = false
        }
        backdrop.backgroundColor = background.cgColor

        switch animation {
        case .none:
            outgoing.opacity = p < 0.5 ? 1 : 0
            incoming.opacity = p < 0.5 ? 0 : 1

        case .basic:
            if vertical {
                outgoing.transform = CATransform3DMakeTranslation(0, sign * h * p, 0)
                incoming.transform = CATransform3DMakeTranslation(0, -sign * h * (1 - p), 0)
            } else {
                outgoing.transform = CATransform3DMakeTranslation(sign * w * p, 0, 0)
                incoming.transform = CATransform3DMakeTranslation(-sign * w * (1 - p), 0, 0)
            }

        case .fade, .fadeWhite:
            backdrop.backgroundColor = animation == .fadeWhite ? NSColor.white.cgColor : NSColor.black.cgColor
            if p < 0.5 {
                outgoing.opacity = Float(1 - p * 2)
                incoming.opacity = 0
            } else {
                outgoing.opacity = 0
                incoming.opacity = Float((p - 0.5) * 2)
            }

        case .stackLeft, .stackRight, .stackUp, .stackDown:
            let offset: CGPoint = switch animation {
            case .stackLeft: CGPoint(x: w, y: 0)
            case .stackRight: CGPoint(x: -w, y: 0)
            case .stackUp: CGPoint(x: 0, y: h)
            case .stackDown: CGPoint(x: 0, y: -h)
            default: .zero
            }
            if forward {
                outgoing.zPosition = 0
                outgoing.opacity = Float(1 - 0.35 * p)
                let scale = 1 - 0.03 * p
                outgoing.transform = CATransform3DMakeScale(scale, scale, 1)

                incoming.zPosition = 10
                incoming.transform = CATransform3DMakeTranslation(offset.x * (1 - p), offset.y * (1 - p), 0)
                incoming.shadowColor = NSColor.black.cgColor
                incoming.shadowOpacity = Float(0.35 * (1 - p * 0.5))
                incoming.shadowRadius = 18
                incoming.shadowOffset = .zero
            } else {
                incoming.zPosition = 0
                incoming.opacity = Float(0.65 + 0.35 * p)
                let scale = 0.97 + 0.03 * p
                incoming.transform = CATransform3DMakeScale(scale, scale, 1)

                outgoing.zPosition = 10
                outgoing.transform = CATransform3DMakeTranslation(offset.x * p, offset.y * p, 0)
                outgoing.shadowColor = NSColor.black.cgColor
                outgoing.shadowOpacity = Float(0.35 * (1 - p * 0.5))
                outgoing.shadowRadius = 18
                outgoing.shadowOffset = .zero
            }

        case .flip, .flipLeft, .flipRight:
            let hingeLeft: Bool = switch animation {
            case .flipLeft: true
            case .flipRight: false
            default: !layout.reversed
            }
            var perspective = CATransform3DIdentity
            perspective.m34 = -1.0 / max(900, w * 1.4)
            let anchorX: CGFloat = hingeLeft ? 0 : 1
            let edgeX: CGFloat = hingeLeft ? 0 : w
            let dir: CGFloat = (hingeLeft ? -1 : 1) * (forward ? 1 : -1)

            if p < 0.5 {
                let phase = p * 2
                let angle = dir * (.pi / 2) * phase
                outgoing.anchorPoint = CGPoint(x: anchorX, y: 0.5)
                outgoing.position = CGPoint(x: edgeX, y: h / 2)
                outgoing.transform = CATransform3DRotate(perspective, angle, 0, 1, 0)
                outgoing.opacity = Float(1 - 0.25 * phase)
                outgoing.zPosition = 10
                incoming.opacity = 0
            } else {
                let phase = (p - 0.5) * 2
                let angle = -dir * (.pi / 2) * (1 - phase)
                incoming.anchorPoint = CGPoint(x: anchorX, y: 0.5)
                incoming.position = CGPoint(x: edgeX, y: h / 2)
                incoming.transform = CATransform3DRotate(perspective, angle, 0, 1, 0)
                incoming.opacity = Float(0.75 + 0.25 * phase)
                incoming.zPosition = 10
                outgoing.opacity = 0
            }

        case .cubeInside, .cubeOutside:
            let outside: CGFloat = animation == .cubeOutside ? 1 : -1
            var perspective = CATransform3DIdentity
            perspective.m34 = -1.0 / max(900, max(w, h) * 1.35)

            if vertical {
                let seamY = sign < 0 ? h * (1 - p) : h * p
                let outAnchorY: CGFloat = sign < 0 ? 1 : 0
                let inAnchorY: CGFloat = sign < 0 ? 0 : 1
                let outAngle = outside * sign * (.pi / 2) * p
                let inAngle = -outside * sign * (.pi / 2) * (1 - p)

                outgoing.anchorPoint = CGPoint(x: 0.5, y: outAnchorY)
                outgoing.position = CGPoint(x: w / 2, y: seamY)
                outgoing.transform = CATransform3DRotate(perspective, outAngle, 1, 0, 0)

                incoming.anchorPoint = CGPoint(x: 0.5, y: inAnchorY)
                incoming.position = CGPoint(x: w / 2, y: seamY)
                incoming.transform = CATransform3DRotate(perspective, inAngle, 1, 0, 0)
            } else {
                let seamX = sign < 0 ? w * (1 - p) : w * p
                let outAnchorX: CGFloat = sign < 0 ? 1 : 0
                let inAnchorX: CGFloat = sign < 0 ? 0 : 1
                let outAngle = outside * sign * (.pi / 2) * p
                let inAngle = -outside * sign * (.pi / 2) * (1 - p)

                outgoing.anchorPoint = CGPoint(x: outAnchorX, y: 0.5)
                outgoing.position = CGPoint(x: seamX, y: h / 2)
                outgoing.transform = CATransform3DRotate(perspective, outAngle, 0, 1, 0)

                incoming.anchorPoint = CGPoint(x: inAnchorX, y: 0.5)
                incoming.position = CGPoint(x: seamX, y: h / 2)
                incoming.transform = CATransform3DRotate(perspective, inAngle, 0, 1, 0)
            }
        }
    }
}

@MainActor
final class PageTransitionOverlay: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private let backdropLayer = CALayer()
    private let outgoingLayer = CALayer()
    private let incomingLayer = CALayer()

    private var animationStyle = PageTransitionAnimation.basic
    private var forward = true
    private var layout = SeriesLayout(Preferences())
    private var readerBackground = NSColor.black
    private var rubberBandOnly = false
    private(set) var progress: CGFloat = 0

    private var animTimer: Timer?
    private var animStartTime: TimeInterval = 0
    private var animDuration: TimeInterval = 0.22
    private var animFrom: CGFloat = 0
    private var animTo: CGFloat = 1
    private var onComplete: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(backdropLayer)
        outgoingLayer.contentsGravity = .resizeAspectFill
        incomingLayer.contentsGravity = .resizeAspectFill
        layer?.addSublayer(outgoingLayer)
        layer?.addSublayer(incomingLayer)
    }

    required init?(coder: NSCoder) { nil }

    var isActive: Bool { !isHidden }

    func begin(outgoingImage: CGImage?,
               incomingImage: CGImage?,
               animation: PageTransitionAnimation,
               forward: Bool,
               layout: SeriesLayout,
               background: NSColor,
               rubberBandOnly: Bool = false) {
        cancelAnimation()
        self.animationStyle = animation
        self.forward = forward
        self.layout = layout
        self.readerBackground = background
        self.rubberBandOnly = rubberBandOnly
        self.progress = 0

        let size = bounds.size
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.frame = CGRect(origin: .zero, size: size)
        backdropLayer.backgroundColor = background.cgColor

        outgoingLayer.contents = outgoingImage
        outgoingLayer.contentsScale = scale
        outgoingLayer.frame = CGRect(origin: .zero, size: size)

        incomingLayer.contents = incomingImage
        incomingLayer.contentsScale = scale
        incomingLayer.frame = CGRect(origin: .zero, size: size)
        incomingLayer.isHidden = rubberBandOnly || incomingImage == nil
        CATransaction.commit()

        isHidden = false
        setProgress(0)
    }

    func setProgress(_ value: CGFloat) {
        progress = value
        if rubberBandOnly {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let vertical = layout.layout == .vertical
            let sign = PageTransitionMath.motionSign(forward: forward, layout: layout)
            let axis = vertical ? bounds.height : bounds.width
            let offset = PageTransitionMath.rubberBand(sign * axis * value, dimension: axis)
            outgoingLayer.transform = vertical
                ? CATransform3DMakeTranslation(0, offset, 0)
                : CATransform3DMakeTranslation(offset, 0, 0)
            outgoingLayer.opacity = 1
            incomingLayer.isHidden = true
            CATransaction.commit()
            return
        }
        PageTransitionMath.apply(
            animation: animationStyle,
            outgoing: outgoingLayer,
            incoming: incomingLayer,
            backdrop: backdropLayer,
            background: readerBackground,
            size: bounds.size,
            progress: value,
            forward: forward,
            layout: layout
        )
    }

    func animate(to target: CGFloat, duration: TimeInterval, completion: @escaping () -> Void) {
        cancelAnimation()
        let actualDuration = max(0.05, duration)
        animFrom = progress
        animTo = target
        animDuration = actualDuration
        animStartTime = ProcessInfo.processInfo.systemUptime
        onComplete = completion

        let interval: TimeInterval = 1.0 / 120.0
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stepAnimation() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
    }

    private func stepAnimation() {
        let elapsed = ProcessInfo.processInfo.systemUptime - animStartTime
        let raw = CGFloat(min(1, max(0, elapsed / animDuration)))
        let eased = PageTransitionMath.easeOut(raw)
        setProgress(animFrom + (animTo - animFrom) * eased)
        if raw >= 1 {
            let done = onComplete
            cancelAnimation()
            done?()
        }
    }

    func cancelAnimation() {
        animTimer?.invalidate()
        animTimer = nil
        onComplete = nil
    }

    func finish() {
        cancelAnimation()
        outgoingLayer.contents = nil
        incomingLayer.contents = nil
        isHidden = true
        progress = 0
    }
}
