import AppKit
@testable import MiniWhisper
import Testing

// MARK: - MenuBarIconTests

@MainActor struct MenuBarIconTests {
  // MARK: Internal

  @Test func `every degradation maps to its visual category`() {
    #expect(MenuBarIcon.DegradedCategory(degradation: nil) == nil)
    #expect(MenuBarIcon.DegradedCategory(degradation: .accessibilityDenied) == .permissions)
    #expect(MenuBarIcon.DegradedCategory(degradation: .microphoneAccessDenied) == .permissions)
    #expect(MenuBarIcon.DegradedCategory(degradation: .modelMissing) == .model)
    #expect(MenuBarIcon.DegradedCategory(degradation: .gateMissing) == .model)
    #expect(MenuBarIcon.DegradedCategory(degradation: .modelSetupFailed) == .model)
    #expect(MenuBarIcon.DegradedCategory(degradation: .engineKeyMissing) == .credential)
    #expect(MenuBarIcon.DegradedCategory(degradation: .cleanupKeyMissing) == .credential)
    #expect(MenuBarIcon.DegradedCategory(degradation: .hotkeyTapDead) == .error)
    #expect(MenuBarIcon.DegradedCategory(degradation: .settingsFileUnreadable) == .error)
    #expect(MenuBarIcon.DegradedCategory(degradation: .historyFileUnreadable) == .error)
  }

  @Test func `healthy icons are templates and degraded icons keep their warning colour`() {
    let healthy = MenuBarIcon.image(
      for: .init(channel: .release, degraded: nil), accessibilityName: "MiniWhisper",
    )
    #expect(healthy.size == MenuBarIcon.iconSize)
    #expect(healthy.isTemplate)
    #expect(healthy.accessibilityDescription == "MiniWhisper")

    for category in MenuBarIcon.DegradedCategory.allCases {
      let degraded = MenuBarIcon.image(
        for: .init(channel: .nightly, degraded: category), accessibilityName: "MiniWhisper Nightly",
      )
      #expect(degraded.size == MenuBarIcon.iconSize)
      #expect(!degraded.isTemplate)
      #expect(degraded
        .accessibilityDescription == "MiniWhisper Nightly, \(category.accessibilitySuffix)")
    }
  }

  @Test func `the three channels render distinct silhouettes`() {
    let release = rasterize(
      MenuBarIcon.image(for: .init(channel: .release, degraded: nil)),
      dark: false,
    ).rgba
    let nightly = rasterize(
      MenuBarIcon.image(for: .init(channel: .nightly, degraded: nil)),
      dark: false,
    ).rgba
    let dev = rasterize(
      MenuBarIcon.image(for: .init(channel: .dev, degraded: nil)),
      dark: false,
    ).rgba

    #expect(release != nightly)
    #expect(release != dev)
    #expect(nightly != dev)
  }

  @Test func `each degraded category renders a distinct orange badge and adapts to appearance`() {
    let healthyDark = rasterize(
      MenuBarIcon.image(for: .init(channel: .nightly, degraded: nil)), dark: true,
    ).rgba
    var renderedByCategory: [MenuBarIcon.DegradedCategory: Data] = [:]

    for category in MenuBarIcon.DegradedCategory.allCases {
      let image = MenuBarIcon.image(for: .init(channel: .nightly, degraded: category))
      let light = rasterize(image, dark: false).rgba
      let dark = rasterize(image, dark: true).rgba

      #expect(dark != healthyDark)
      #expect(light != dark)
      #expect(containsOrangePixel(light))
      #expect(containsOrangePixel(dark))
      renderedByCategory[category] = dark
    }

    #expect(Set(renderedByCategory.values).count == MenuBarIcon.DegradedCategory.allCases.count)
  }

  @Test func `no channel or degraded variant clips against the 22 pt canvas edges`() {
    let channels: [Channel.Kind] = [.release, .nightly, .dev]
    let categories: [MenuBarIcon.DegradedCategory?] = [nil] + MenuBarIcon.DegradedCategory.allCases
    for channel in channels {
      for category in categories {
        let bitmap = rasterize(
          MenuBarIcon.image(for: .init(channel: channel, degraded: category)), dark: false,
        )
        #expect(!hasOpaqueBorderPixel(
          bitmap.rgba,
          size: pixelSize,
          bytesPerRow: bitmap.bytesPerRow,
        ))
      }
    }
  }

  // MARK: Private

  private let pixelSize = Int(MenuBarIcon.iconSize.width * 2)

  private func rasterize(_ image: NSImage, dark: Bool) -> (rgba: Data, bytesPerRow: Int) {
    let pixels = pixelSize
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0,
    )!
    rep.size = MenuBarIcon.iconSize
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    appearance.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      image.draw(
        in: NSRect(origin: .zero, size: MenuBarIcon.iconSize), from: .zero, operation: .sourceOver,
        fraction: 1.0,
      )
      NSGraphicsContext.restoreGraphicsState()
    }
    return (Data(bytes: rep.bitmapData!, count: rep.bytesPerRow * pixels), rep.bytesPerRow)
  }

  private func hasOpaqueBorderPixel(_ rgba: Data, size: Int, bytesPerRow: Int) -> Bool {
    rgba.withUnsafeBytes { raw in
      let bytes = raw.bindMemory(to: UInt8.self)
      for i in 0 ..< size {
        let edges = [
          (i, 0), (i, size - 1),
          (0, i), (size - 1, i),
        ]
        for (x, y) in edges {
          let alpha = bytes[y * bytesPerRow + x * 4 + 3]
          if alpha > 20 {
            return true
          }
        }
      }
      return false
    }
  }

  private func containsOrangePixel(_ rgba: Data) -> Bool {
    rgba.withUnsafeBytes { raw in
      let bytes = raw.bindMemory(to: UInt8.self)
      for i in stride(from: 0, to: bytes.count, by: 4) {
        let r = Int(bytes[i])
        let g = Int(bytes[i + 1])
        let b = Int(bytes[i + 2])
        let a = Int(bytes[i + 3])
        if a > 120, r > 180, g > 70, g < 190, b < 60 {
          return true
        }
      }
      return false
    }
  }
}
