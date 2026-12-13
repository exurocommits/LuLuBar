import AppKit

/// Custom NSView rendered directly inside the macOS menu bar item:
/// two stacked tabular-nums speed readouts (upload top, download bottom) + compact LED activity bar.
final class StatusBarView: NSView {
    private var upText: String = "0 B/s"
    private var downText: String = "0 B/s"
    private var upLevel: Double = 0    // 0...1
    private var downLevel: Double = 0  // 0...1
    private var filterWarning: Bool = false
    private var isPaused: Bool = false

    private let onClick: () -> Void

    init(frame: NSRect, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func update(upRate: Double, downRate: Double, filterWarning: Bool, isPaused: Bool) {
        self.upText = ByteFormatter.speed(upRate)
        self.downText = ByteFormatter.speed(downRate)
        // Log-scaled activity meter (1 KB/s -> ~0.25, 100 KB/s -> ~0.6, 5 MB/s -> 1.0)
        self.upLevel = Self.logLevel(upRate)
        self.downLevel = Self.logLevel(downRate)
        self.filterWarning = filterWarning
        self.isPaused = isPaused
        needsDisplay = true
    }

    private static func logLevel(_ bytesPerSec: Double) -> Double {
        guard bytesPerSec > 32 else { return 0 }
        let logVal = log10(bytesPerSec / 32.0) / 5.2 // ~5 MB/s hits 1.0
        return min(1.0, max(0.08, logVal))
    }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let primaryColor: NSColor = isDark ? NSColor.white.withAlphaComponent(0.95) : NSColor.black.withAlphaComponent(0.9)
        let mutedColor: NSColor = isDark ? NSColor.white.withAlphaComponent(0.24) : NSColor.black.withAlphaComponent(0.20)
        let upTint = NSColor(calibratedRed: 0.78, green: 0.52, blue: 1.0, alpha: 1.0)
        let downTint = NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 1.0)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right

        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isPaused ? primaryColor.withAlphaComponent(0.5) : primaryColor,
            .paragraphStyle: paragraph
        ]

        let textWidth: CGFloat = 56
        let topRect = NSRect(x: 2, y: bounds.height - 11.5, width: textWidth, height: 10.5)
        let bottomRect = NSRect(x: 2, y: 1.5, width: textWidth, height: 10.5)

        (upText as NSString).draw(in: topRect, withAttributes: attrs)
        (downText as NSString).draw(in: bottomRect, withAttributes: attrs)

        // Vertical segmented LED meter (6 columns x 2 halves: upper = upload, lower = download)
        let meterX = textWidth + 6
        let colCount = 6
        let colWidth: CGFloat = 2.6
        let colGap: CGFloat = 1.6
        let midY = bounds.height / 2.0
        let halfH: CGFloat = 6.5

        let activeUpCols = Int(round(upLevel * Double(colCount)))
        let activeDownCols = Int(round(downLevel * Double(colCount)))

        for i in 0..<colCount {
            let x = meterX + CGFloat(i) * (colWidth + colGap)
            let upBar = NSRect(x: x, y: midY + 0.8, width: colWidth, height: halfH)
            let downBar = NSRect(x: x, y: midY - 0.8 - halfH, width: colWidth, height: halfH)

            let upPath = NSBezierPath(roundedRect: upBar, xRadius: 0.8, yRadius: 0.8)
            if !isPaused && i < activeUpCols {
                (i < 2 ? primaryColor : upTint).setFill()
            } else {
                mutedColor.setFill()
            }
            upPath.fill()

            let downPath = NSBezierPath(roundedRect: downBar, xRadius: 0.8, yRadius: 0.8)
            if !isPaused && i < activeDownCols {
                (i < 2 ? primaryColor : downTint).setFill()
            } else {
                mutedColor.setFill()
            }
            downPath.fill()
        }

        // Subtle amber warning dot if LuLu Network Filter is not active yet
        if filterWarning {
            let dotSize: CGFloat = 5.0
            let dotRect = NSRect(
                x: bounds.width - dotSize - 2,
                y: bounds.height - dotSize - 2,
                width: dotSize,
                height: dotSize
            )
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
    }
}
