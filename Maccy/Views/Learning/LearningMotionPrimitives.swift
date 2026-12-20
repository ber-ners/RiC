import AppKit
import QuartzCore
import SwiftUI

// MARK: - Margin Motion Primitives

/// Margin 风格按压反馈按钮样式：按下缩放 0.95 + 轻微降透明度，释放用 press 0.08s。
struct MarginPressButtonStyle: ButtonStyle {
  var scale: CGFloat = 0.95
  var opacity: CGFloat = 0.9

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
      .opacity(configuration.isPressed ? opacity : 1)
      .animation(
        LearningMotion.resolve(configuration.isPressed ? LearningMotion.press : LearningMotion.hover, reduceMotion: reduceMotion),
        value: configuration.isPressed
      )
  }
}

/// Margin 风格悬停高亮：通过统一 hover token 驱动填充变化，避免多套 timing 互相打断。
struct MarginHoverHighlightModifier: ViewModifier {
  var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
  var baseOpacity: Double = 0.0
  var hoverOpacity: Double = 0.05
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  func body(content: Content) -> some View {
    content
      .background {
        shape
          .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? hoverOpacity : baseOpacity))
          .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
      }
      .onHover { hovering in
        isHovered = hovering
      }
  }
}

extension View {
  /// 通用 Margin 悬停高亮修饰器。
  func marginHoverHighlight(
    shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)),
    baseOpacity: Double = 0.0,
    hoverOpacity: Double = 0.05
  ) -> some View {
    modifier(MarginHoverHighlightModifier(shape: shape, baseOpacity: baseOpacity, hoverOpacity: hoverOpacity))
  }
}

/// 数字滚动文本：数值变化时仅变化的字形做翻转/滚动过渡（Margin DigitFlip 语义）。
struct MarginNumericText: View {
  let value: Int
  var font: Font = .system(size: 22, weight: .bold, design: .rounded).monospacedDigit()
  var color: Color = .primary
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Text("\(value)")
      .font(font)
      .foregroundStyle(color)
      .contentTransition(.numericText(value: Double(value)))
      .animation(
        LearningMotion.resolve(LearningMotion.digitFlip, reduceMotion: reduceMotion),
        value: value
      )
      .accessibilityLabel("\(value)")
  }
}

/// 带进度推进的环形/线性进度动画值包装：统一 progress token。
struct MarginAnimatedProgress: View {
  let progress: Double
  var tint: Color = LearningTheme.accent
  var height: CGFloat = 4
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var clamped: Double {
    guard progress.isFinite, !progress.isNaN else { return 0 }
    return max(0, min(1, progress))
  }

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.primary.opacity(0.07))
        Capsule()
          .fill(tint.opacity(0.9))
          .frame(width: clamped > 0 ? max(height, geo.size.width * clamped) : 0)
          .animation(LearningMotion.resolve(LearningMotion.progress, reduceMotion: reduceMotion), value: clamped)
      }
    }
    .frame(height: height)
  }
}

/// 侧栏选中胶囊的几何优先动画容器：切换时仅滑动选中指示，不重排内容。
struct MarginSelectionCapsule: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let isSelected: Bool
  var cornerRadius: CGFloat = 8

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    if isSelected {
      shape.fill(LearningTheme.sidebarSelectedFill(for: visualStyle))
    }
  }
}

// MARK: - Circular Appearance Reveal (AppKit + Core Animation)

/// 明暗 / 窗口材质切换的圆形扩散揭示：
/// 仅在内存中截取当前窗口快照，用 even-odd 反选圆形遮罩揭开其下的新界面；
/// 不新增毛玻璃层、不启动定时器或帧循环，减弱动态效果时直接切换。
@MainActor
enum LearningCircularReveal {
  /// 与布局重排 token（`LearningMotion.reflow`）对齐的克制揭示时长。
  static let duration: TimeInterval = LearningMotion.reflowDuration
  private static var activeOverlays: [ObjectIdentifier: CircularRevealOverlay] = [:]

  static func perform(
    in window: NSWindow?,
    fallbackIsLight: Bool? = nil,
    alsoAnimate otherWindows: [NSWindow] = [],
    reduceMotion: Bool = false,
    changes: () -> Void
  ) {
    guard !reduceMotion,
          !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      changes()
      return
    }

    var targets: [(window: NSWindow, useEventOrigin: Bool)] = []
    if let window, window.isVisible, !window.isMiniaturized {
      targets.append((window, true))
    }
    for other in otherWindows where other.isVisible && !other.isMiniaturized {
      if !targets.contains(where: { $0.window === other }) {
        targets.append((other, false))
      }
    }
    guard !targets.isEmpty else {
      changes()
      return
    }

    var prepared: [CircularRevealOverlay] = []
    for (targetWindow, useEventOrigin) in targets {
      let key = ObjectIdentifier(targetWindow)
      // 连续快速切换时立刻结束上一轮覆盖层，重新截取当前界面快照。
      activeOverlays[key]?.finish()
      guard let contentView = targetWindow.contentView,
            contentView.bounds.width > 1,
            contentView.bounds.height > 1 else {
        continue
      }
      if contentView.layer == nil {
        contentView.wantsLayer = true
      }
      guard let hostLayer = contentView.layer,
            let snapshot = makeSnapshot(of: contentView, fallbackIsLight: fallbackIsLight) else {
        continue
      }

      // SwiftUI 的 NSHostingView 会自行管理子视图层级，直接加子视图不会挂到其 backing layer；
      // 这里以 CALayer 覆盖在宿主 layer 之上，天然不参与命中测试（点击穿透）。
      let bounds = hostLayer.bounds
      let overlayLayer = CALayer()
      overlayLayer.frame = bounds
      overlayLayer.contents = snapshot
      overlayLayer.contentsGravity = .resize
      overlayLayer.contentsScale = targetWindow.backingScaleFactor
      overlayLayer.backgroundColor = NSColor.clear.cgColor
      overlayLayer.zPosition = 10_000

      let mask = CAShapeLayer()
      mask.frame = bounds
      mask.fillColor = NSColor.black.cgColor
      mask.fillRule = .evenOdd

      let originInOverlay: CGPoint
      if useEventOrigin,
         let event = NSApp.currentEvent,
         event.type == .leftMouseDown || event.type == .leftMouseUp ||
         event.type == .rightMouseDown || event.type == .rightMouseUp {
        let point = contentView.convert(event.locationInWindow, from: nil)
        originInOverlay = contentView.isFlipped == hostLayer.isGeometryFlipped
          ? point
          : CGPoint(x: point.x, y: bounds.height - point.y)
      } else {
        originInOverlay = CGPoint(x: bounds.midX, y: bounds.midY)
      }
      let radius = farthestCornerDistance(from: originInOverlay, in: bounds)

      let startPath = inverseCirclePath(bounds: bounds, center: originInOverlay, radius: 0)
      let endPath = inverseCirclePath(bounds: bounds, center: originInOverlay, radius: radius)
      mask.path = endPath
      overlayLayer.mask = mask
      hostLayer.addSublayer(overlayLayer)

      let overlay = CircularRevealOverlay(
        window: targetWindow,
        overlayLayer: overlayLayer,
        maskLayer: mask,
        startPath: startPath,
        endPath: endPath
      )
      activeOverlays[key] = overlay
      prepared.append(overlay)
    }

    // 旧界面快照已覆盖在窗口之上，再应用新外观，确保圆形扩散内只露出新界面。
    changes()

    guard !prepared.isEmpty else { return }
    let timing = CAMediaTimingFunction(name: .easeInEaseOut)
    for overlay in prepared {
      let animation = CABasicAnimation(keyPath: "path")
      animation.fromValue = overlay.startPath
      animation.toValue = overlay.endPath
      animation.duration = duration
      animation.timingFunction = timing
      CATransaction.begin()
      CATransaction.setCompletionBlock {
        Task { @MainActor in
          overlay.finish()
        }
      }
      overlay.maskLayer.add(animation, forKey: "learningCircularReveal")
      CATransaction.commit()
    }
  }

  fileprivate static func finish(_ overlay: CircularRevealOverlay) {
    if let key = activeOverlays.first(where: { $0.value === overlay })?.key {
      activeOverlays.removeValue(forKey: key)
    }
    overlay.cleanupAndRemove()
  }

  /// 窗口关闭时清理可能仍在播放的揭示覆盖层，避免残留引用。
  static func cancelAll(in window: NSWindow?) {
    guard let window else { return }
    let key = ObjectIdentifier(window)
    activeOverlays[key]?.finish()
  }

  private static func makeSnapshot(of view: NSView, fallbackIsLight: Bool?) -> CGImage? {
    let bounds = view.bounds
    // 系统毛玻璃视图无法被 cacheDisplay 真实采样（会渲染成不透明白底），
    // 快照期间临时隐藏并改由窗口外观对应的底色垫底，避免揭示瞬间白闪。
    let effectViews = visualEffectSubviews(in: view)
    let previousHidden = effectViews.map(\.isHidden)
    effectViews.forEach { $0.isHidden = true }
    defer {
      for (effectView, hidden) in zip(effectViews, previousHidden) {
        effectView.isHidden = hidden
      }
    }

    if let rep = view.bitmapImageRepForCachingDisplay(in: bounds) {
      view.cacheDisplay(in: bounds, to: rep)
      if let image = rep.cgImage,
         let composited = compositedSnapshot(image, window: view.window, fallbackIsLight: fallbackIsLight) {
        return composited
      }
      if let image = rep.cgImage { return image }
    }
    let scale = view.window?.backingScaleFactor ?? max(1, view.layer?.contentsScale ?? 1)
    let width = max(1, Int((bounds.width * scale).rounded()))
    let height = max(1, Int((bounds.height * scale).rounded()))
    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.scaleBy(x: scale, y: scale)
    guard let layer = view.layer else { return nil }
    layer.render(in: context)
    return context.makeImage()
  }

  private static func visualEffectSubviews(in view: NSView) -> [NSVisualEffectView] {
    var result: [NSVisualEffectView] = []
    var stack: [NSView] = [view]
    while let current = stack.popLast() {
      if let effect = current as? NSVisualEffectView {
        result.append(effect)
      }
      stack.append(contentsOf: current.subviews)
    }
    return result
  }

  private static func compositedSnapshot(
    _ image: CGImage,
    window: NSWindow?,
    fallbackIsLight: Bool?
  ) -> CGImage? {
    let width = image.width
    let height = image.height
    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    let fallback = snapshotBackgroundColor(window: window, fallbackIsLight: fallbackIsLight)
    context.setFillColor(fallback.cgColor)
    context.fill(rect)
    context.draw(image, in: rect)
    return context.makeImage()
  }

  private static func snapshotBackgroundColor(window: NSWindow?, fallbackIsLight: Bool?) -> NSColor {
    if let window, window.isOpaque {
      let backgroundColor = window.backgroundColor.usingColorSpace(.deviceRGB)
      if let backgroundColor, backgroundColor.alphaComponent > 0.5 {
        return backgroundColor
      }
    }
    if let fallbackIsLight {
      return LearningTheme.solidCanvasNSColor(isDark: !fallbackIsLight)
    }
    let appearance = window?.effectiveAppearance ?? NSApp.effectiveAppearance
    var resolved: NSColor?
    appearance.performAsCurrentDrawingAppearance {
      resolved = NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB)
    }
    return resolved ?? NSColor(calibratedWhite: 0.15, alpha: 1)
  }

  private static func farthestCornerDistance(from point: CGPoint, in bounds: CGRect) -> CGFloat {
    let corners = [
      CGPoint(x: bounds.minX, y: bounds.minY),
      CGPoint(x: bounds.maxX, y: bounds.minY),
      CGPoint(x: bounds.minX, y: bounds.maxY),
      CGPoint(x: bounds.maxX, y: bounds.maxY)
    ]
    return corners.reduce(0) { partial, corner in
      max(partial, hypot(corner.x - point.x, corner.y - point.y))
    }
  }

  private static func inverseCirclePath(bounds: CGRect, center: CGPoint, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    path.addRect(bounds)
    path.addEllipse(in: CGRect(
      x: center.x - radius,
      y: center.y - radius,
      width: radius * 2,
      height: radius * 2
    ))
    return path
  }
}

/// 揭示覆盖层：持有直接挂在窗口宿主 layer 上的快照与反选遮罩；
/// 缩放/关闭或动画结束时自动移除，不拦截任何鼠标事件。
fileprivate final class CircularRevealOverlay: NSObject {
  private weak var hostWindow: NSWindow?
  private let overlayLayer: CALayer
  let maskLayer: CAShapeLayer
  let startPath: CGPath
  let endPath: CGPath
  private var isCleanedUp = false

  init(
    window: NSWindow,
    overlayLayer: CALayer,
    maskLayer: CAShapeLayer,
    startPath: CGPath,
    endPath: CGPath
  ) {
    self.hostWindow = window
    self.overlayLayer = overlayLayer
    self.maskLayer = maskLayer
    self.startPath = startPath
    self.endPath = endPath
    super.init()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(hostWindowDidChange),
      name: NSWindow.didResizeNotification,
      object: window
    )
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(hostWindowDidChange),
      name: NSWindow.willCloseNotification,
      object: window
    )
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  @objc private func hostWindowDidChange(_ notification: Notification) {
    finish()
  }

  func finish() {
    guard !isCleanedUp else { return }
    LearningCircularReveal.finish(self)
  }

  func cleanupAndRemove() {
    guard !isCleanedUp else { return }
    isCleanedUp = true
    NotificationCenter.default.removeObserver(self)
    maskLayer.removeAllAnimations()
    overlayLayer.mask = nil
    overlayLayer.contents = nil
    overlayLayer.removeFromSuperlayer()
    hostWindow = nil
  }
}

// MARK: - Hover Tilt + Radial Spotlight

/// 卡片悬停轻 3D 倾斜与径向探照高光（Margin 质感）：
/// 事件驱动、无定时器/帧循环；不改变阴影半径；减弱动态效果时完全禁用。
struct HoverTiltLightModifier: ViewModifier {
  var maxTiltDegrees: Double = 3.0
  var perspective: CGFloat = 0.50
  var cornerRadius: CGFloat = LearningTheme.bookCornerRadius
  var spotlightRadius: CGFloat = 0.72

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false
  @State private var tiltAngle: Double = 0
  @State private var tiltAxis: (x: CGFloat, y: CGFloat, z: CGFloat) = (1, 0, 0)
  @State private var spotlightPoint = CGPoint(x: 0.5, y: 0.5)
  @State private var cardSize = CGSize(width: 1, height: 1)

  private var isActive: Bool {
    isHovered && !reduceMotion
  }

  private var spotlightColor: Color {
    LearningTheme.prefersLightBackdropText(for: visualStyle)
      ? Color.white.opacity(0.06)
      : Color.white.opacity(0.09)
  }

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    content
      .background {
        GeometryReader { proxy in
          Color.clear
            .onAppear { cardSize = proxy.size }
            .onChange(of: proxy.size) { _, newSize in
              cardSize = newSize
            }
        }
      }
      .overlay {
        if isActive {
          GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)
            let radius = max(width, height) * spotlightRadius
            RadialGradient(
              gradient: Gradient(stops: [
                .init(color: spotlightColor, location: 0),
                .init(color: spotlightColor.opacity(0.45), location: 0.42),
                .init(color: .clear, location: 1)
              ]),
              center: .center,
              startRadius: 0,
              endRadius: radius
            )
            .frame(width: radius * 2, height: radius * 2)
            .position(
              x: spotlightPoint.x * width,
              y: spotlightPoint.y * height
            )
          }
          .clipShape(shape)
          .allowsHitTesting(false)
          .transition(.opacity)
          .accessibilityHidden(true)
        }
      }
      .onChange(of: reduceMotion) { _, enabled in
        if enabled {
          var transaction = Transaction()
          transaction.animation = nil
          withTransaction(transaction) {
            isHovered = false
            tiltAngle = 0
          }
        }
      }
      .onContinuousHover(coordinateSpace: .local) { phase in
        guard !reduceMotion else { return }
        switch phase {
        case .active(let point):
          let width = max(cardSize.width, 1)
          let height = max(cardSize.height, 1)
          let nx = min(max(point.x / width, 0), 1)
          let ny = min(max(point.y / height, 0), 1)
          let dx = Double((nx - 0.5) * 2)
          let dy = Double((ny - 0.5) * 2)
          let magnitude = min(1.0, hypot(dx, dy))
          spotlightPoint = CGPoint(x: nx, y: ny)
          if !isHovered {
            withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
              isHovered = true
            }
          }
          // 仅对倾斜参数发起显式动画，避免鼠标每移动 1px 就给整棵 content 子树套动画事务。
          withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
            if magnitude > 0.0001 {
              tiltAxis = (CGFloat(-dy / magnitude), CGFloat(dx / magnitude), 0)
            }
            tiltAngle = maxTiltDegrees * magnitude
          }
        case .ended:
          // 保留上一次 tiltAxis，只让角度弹性归零，避免回正时旋转轴突变。
          withAnimation(LearningMotion.resolve(LearningMotion.softSpring, reduceMotion: reduceMotion)) {
            isHovered = false
            tiltAngle = 0
          }
        }
      }
      .rotation3DEffect(
        .degrees(reduceMotion ? 0 : tiltAngle),
        axis: tiltAxis,
        perspective: perspective
      )
  }
}

extension View {
  /// 悬停轻倾斜 + 径向探照高光；减弱动态效果时完全关闭。
  func marginHoverTiltLight(
    maxTiltDegrees: Double = 3.0,
    perspective: CGFloat = 0.50,
    cornerRadius: CGFloat = LearningTheme.bookCornerRadius,
    spotlightRadius: CGFloat = 0.72
  ) -> some View {
    modifier(
      HoverTiltLightModifier(
        maxTiltDegrees: maxTiltDegrees,
        perspective: perspective,
        cornerRadius: cornerRadius,
        spotlightRadius: spotlightRadius
      )
    )
  }
}
