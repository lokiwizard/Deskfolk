import AppKit
import SwiftUI

// Compile with -D WORKROOM_SNAPSHOTS and run with DESKFOLK_OFFLINE_TEST=1.
@main struct ModelCardLayoutCheck: App {
    @StateObject private var store = Workspace()
    @State private var typography = InterfaceTypography()

    var body: some Scene {
        Window("Model card layout", id: "check") {
            LibraryView().environmentObject(store).environment(\.interfaceTypography, typography)
                .environment(\.colorScheme, .light)
                .task {
                    do { try await check(); NSApp.terminate(nil) }
                    catch { FileHandle.standardError.write(Data("FAIL \(error)\n".utf8)); exit(1) }
                }
        }
    }

    @MainActor private func check() async throws {
        guard ProcessInfo.processInfo.environment["DESKFOLK_OFFLINE_TEST"] == "1",
              let window = NSApp.windows.first(where: { $0.canBecomeKey }),
              let view = window.contentView else { throw APIError(message: "Expected offline test window") }
        let providers = [("claude", "Claude Code"), ("antigravity", "Antigravity"), ("codex", "Codex")]
        store.data.providers = providers.map { Provider(agent: $0.0, name: $0.1, command: "", path: "", version: "",
                                                         installed: true, supported: true) }
        let models = [(0, "haiku"), (1, "gemini-4-neon-medium"), (2, "gpt-6.2-sol"),
                      (1, "gemini-4-hydrogen-medium"), (2, "gpt-6.2-astra"), (0, "")]
        store.data.profiles = models.enumerated().map { i, m in
            Profile(id: String(i), provider: providers[m.0].0, model: m.1)
        }
        window.appearance = NSAppearance(named: .aqua)
        for font in [InterfaceTypography(), InterfaceTypography(family: "Georgia", size: 18)] {
            typography = font
            for (width, columns) in [(1100, 5), (680, 3)] {
                window.setContentSize(NSSize(width: width, height: 760))
                try await Task.sleep(for: .milliseconds(350))
                view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    throw APIError(message: "Could not capture model library")
                }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                if let output = ProcessInfo.processInfo.environment["DESKFOLK_CARD_CAPTURES"] {
                    let url = URL(fileURLWithPath: output).appendingPathComponent("cards-\(width)-\(font.size).png")
                    try bitmap.representation(using: .png, properties: [:])?.write(to: url)
                }
                let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
                let frames = cardBounds(bitmap, width: Int(view.bounds.width), columns: columns, scale: scale)
                guard frames.count == models.count else {
                    throw APIError(message: "Found \(frames.count) of \(models.count) cards at \(width) pt, font \(font.size)")
                }
                for (index, rect) in frames.enumerated() {
                    let firstInRow = frames[index / columns * columns]
                    guard abs(rect.width - frames[0].width) <= 1,
                          abs(rect.height - frames[0].height) <= 1,
                          abs(rect.minY - firstInRow.minY) <= 1 else {
                        throw APIError(message: "Unequal card bounds at \(width) pt, font \(font.size): \(frames)")
                    }
                }
                print("PASS \(columns) columns, font \(font.size): \(frames)")
            }
        }
    }

    // At an 8 pt inset the card is clear of the rounded corner, icon and labels.
    // Scanning the rendered surface measures its visible border across separate grid rows.
    private func cardBounds(_ image: NSBitmapImageRep, width: Int, columns: Int, scale: CGFloat) -> [CGRect] {
        func white(_ x: Int, _ y: Int) -> Bool {
            guard let color = image.colorAt(x: Int(CGFloat(x)*scale), y: Int(CGFloat(y)*scale))?.usingColorSpace(.sRGB)
            else { return false }
            return min(color.redComponent, color.greenComponent, color.blueComponent) > 0.988
        }
        let expected = CGFloat(width - 50 - (columns-1)*11) / CGFloat(columns)
        let height = Int(CGFloat(image.pixelsHigh) / scale)
        var frames: [CGRect] = []
        for column in 0..<columns {
            let x = Int(25 + CGFloat(column) * (expected + 11)) + 8
            var top = 0
            for y in 0..<height {
                guard !white(x, y) else { continue }
                if y-top > 80 {
                    let scan = top+9
                    var left = x, right = x
                    while left > 0 && white(left-1, scan) { left -= 1 }
                    while right+1 < width && white(right+1, scan) { right += 1 }
                    if abs(CGFloat(right-left+1) - expected) < 5 {
                        frames.append(CGRect(x:left, y:top, width:right-left+1, height:y-top))
                    }
                }
                top = y+1
            }
        }
        // Source order is left-to-right, then top-to-bottom even when cards differ in height.
        return frames.sorted { abs($0.midY-$1.midY) < 30 ? $0.minX < $1.minX : $0.midY < $1.midY }
    }
}
