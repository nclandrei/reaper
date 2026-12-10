import XCTest
@testable import Reaper

final class MenuBarRendererTests: XCTestCase {

    // MARK: - skull

    func testSkullReturnsNonTemplateImage() {
        let img = MenuBarRenderer.skull(fill: 0.5)
        XCTAssertFalse(img.isTemplate)
        XCTAssertEqual(img.size.width, 18, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 18, accuracy: 0.01)
    }

    func testSkullAtDifferentFills() {
        // Green eyes
        let low = MenuBarRenderer.skull(fill: 0.2)
        XCTAssertFalse(low.isTemplate)
        // Yellow eyes
        let mid = MenuBarRenderer.skull(fill: 0.5)
        XCTAssertFalse(mid.isTemplate)
        // Red eyes
        let high = MenuBarRenderer.skull(fill: 0.8)
        XCTAssertFalse(high.isTemplate)
    }

    // MARK: - pillBar

    func testPillBarReturnsTemplateImage() {
        let img = MenuBarRenderer.pillBar(fill: 0.5)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 24, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 10, accuracy: 0.01)
    }

    func testPillBarAtZero() {
        let img = MenuBarRenderer.pillBar(fill: 0.0)
        XCTAssertTrue(img.isTemplate)
        XCTAssertGreaterThan(img.size.width, 0)
    }

    func testPillBarAtFull() {
        let img = MenuBarRenderer.pillBar(fill: 1.0)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 24, accuracy: 0.01)
    }

    // MARK: - segments

    func testSegmentsReturnsTemplateImage() {
        let img = MenuBarRenderer.segments(fill: 0.5)
        XCTAssertTrue(img.isTemplate)
        // 8 segments * (3 + 1.5) - 1.5 = 34.5
        XCTAssertEqual(img.size.width, 34.5, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 10, accuracy: 0.01)
    }

    // MARK: - thinLine

    func testThinLineReturnsTemplateImage() {
        let img = MenuBarRenderer.thinLine(fill: 0.5)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 32, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 4, accuracy: 0.01)
    }

    // MARK: - ringGauge

    func testRingGaugeReturnsTemplateImage() {
        let img = MenuBarRenderer.ringGauge(fill: 0.75)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 14, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 14, accuracy: 0.01)
    }

    func testRingGaugeAtZeroStillReturnsImage() {
        let img = MenuBarRenderer.ringGauge(fill: 0.0)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 14, accuracy: 0.01)
    }

    // MARK: - battery

    func testBatteryReturnsTemplateImage() {
        let img = MenuBarRenderer.battery(fill: 0.5)
        XCTAssertTrue(img.isTemplate)
        // totalW = 26 + 4 = 30
        XCTAssertEqual(img.size.width, 30, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 11, accuracy: 0.01)
    }

    // MARK: - dots

    func testDotsReturnsTemplateImage() {
        let img = MenuBarRenderer.dots(fill: 0.5)
        XCTAssertTrue(img.isTemplate)
        // 8 * (4 + 2.5) - 2.5 = 49.5
        XCTAssertEqual(img.size.width, 49.5, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 4, accuracy: 0.01)
    }

    // MARK: - miniBars

    func testMiniBarsReturnsTemplateImage() {
        let samples = [10.0, 30.0, 50.0, 70.0, 90.0, 60.0, 40.0, 20.0]
        let img = MenuBarRenderer.miniBars(samples: samples)
        XCTAssertTrue(img.isTemplate)
        // 8 * (3 + 1.5) - 1.5 = 34.5
        XCTAssertEqual(img.size.width, 34.5, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 14, accuracy: 0.01)
    }

    func testMiniBarsWithEmptySamples() {
        let img = MenuBarRenderer.miniBars(samples: [])
        XCTAssertTrue(img.isTemplate)
        XCTAssertGreaterThan(img.size.width, 0)
    }

    func testMiniBarsWithFewerThanEightSamples() {
        let img = MenuBarRenderer.miniBars(samples: [50.0, 75.0])
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 34.5, accuracy: 0.01)
    }

    func testMiniBarsWithMoreThanEightSamples() {
        let samples = Array(stride(from: 10.0, through: 100.0, by: 10.0))
        let img = MenuBarRenderer.miniBars(samples: samples)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 34.5, accuracy: 0.01)
    }

    // MARK: - dualStack

    func testDualStackReturnsTemplateImage() {
        let img = MenuBarRenderer.dualStack(cpu: 0.5, mem: 0.7)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 28, accuracy: 0.01)
        XCTAssertEqual(img.size.height, 12, accuracy: 0.01)
    }

    func testDualStackAtZero() {
        let img = MenuBarRenderer.dualStack(cpu: 0.0, mem: 0.0)
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size.width, 28, accuracy: 0.01)
    }

    // MARK: - appOnFire

    private typealias Pixel = (r: Int, g: Int, b: Int, a: Int)

    /// The image's pixels, the top row first, at the renderer's two pixels to a point.
    private func pixels(of image: NSImage) -> (width: Int, height: Int, at: (Int, Int) -> Pixel) {
        let width = Int(image.size.width * 2), height = Int(image.size.height * 2)
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (width, height, { x, y in
            let i = (y * width + x) * 4
            return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
        })
    }

    /// A blue square for an app's icon, with `room` points of a faint shadow around it, as
    /// macOS leaves around a real one.
    private func blueIcon(room: CGFloat = 0) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor(white: 0, alpha: 0.2).setFill()
            rect.fill()
            NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill()
            rect.insetBy(dx: room, dy: room).fill()
            return true
        }
    }

    /// The first and last column and row that `matches`.
    private func bounds(of image: NSImage, where matches: (Pixel) -> Bool) -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
        let map = pixels(of: image)
        var found: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
        for y in 0..<map.height {
            for x in 0..<map.width where matches(map.at(x, y)) {
                found = (min(found?.minX ?? x, x), max(found?.maxX ?? x, x), min(found?.minY ?? y, y), max(found?.maxY ?? y, y))
            }
        }
        return found
    }

    private func isBlue(_ pixel: Pixel) -> Bool {
        pixel.b > 180 && pixel.r < 80 && pixel.g < 80 && pixel.a > 200
    }

    private func burning(_ level: Double, icon: NSImage? = nil, isDarkBar: Bool = true) -> NSImage {
        MenuBarRenderer.appOnFire(fill: 0.3, burn: (level, icon ?? blueIcon()), isDarkBar: isDarkBar, height: 22)
    }

    func testAppOnFireWithNothingBurningIsARingInTheMiddleOfTheBar() {
        let image = MenuBarRenderer.appOnFire(fill: 0.3, burn: nil, isDarkBar: true, height: 22)
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size.width, 18, accuracy: 0.01)
        XCTAssertEqual(image.size.height, 22, accuracy: 0.01)
        let ring = bounds(of: image) { $0.a > 40 }
        XCTAssertEqual(Double((ring?.minX ?? 0) + (ring?.maxX ?? 0)), 35, accuracy: 1)
        XCTAssertEqual(Double((ring?.minY ?? 0) + (ring?.maxY ?? 0)), 43, accuracy: 1)
    }

    func testAppOnFireStaysARingUntilAnAppStartsToWarm() {
        XCTAssertTrue(burning(0.3).isTemplate)
        XCTAssertFalse(burning(0.7).isTemplate)
    }

    func testAppOnFireDrawsTheIconTwelvePointsWideInTheMiddleOfTheBar() {
        let image = burning(2)
        XCTAssertFalse(image.isTemplate)
        XCTAssertEqual(image.size.width, 18, accuracy: 0.01)
        XCTAssertEqual(image.size.height, 22, accuracy: 0.01)
        // 12 points are 24 pixels: columns 6 to 29 of 36, and rows 10 to 33 of 44.
        let icon = bounds(of: image, where: isBlue)
        XCTAssertEqual(Double(icon?.minX ?? -9), 6, accuracy: 1)
        XCTAssertEqual(Double(icon?.maxX ?? -9), 29, accuracy: 1)
        XCTAssertEqual(Double(icon?.minY ?? -9), 10, accuracy: 1)
        XCTAssertEqual(Double(icon?.maxY ?? -9), 33, accuracy: 1)
    }

    func testAppOnFireLeavesOutTheRoomAroundAnIcon() {
        let icon = bounds(of: burning(2, icon: blueIcon(room: 9)), where: isBlue)
        XCTAssertEqual(Double(icon?.minX ?? -9), 6, accuracy: 1)
        XCTAssertEqual(Double(icon?.maxX ?? -9), 29, accuracy: 1)
        XCTAssertEqual(Double(icon?.minY ?? -9), 10, accuracy: 1)
        XCTAssertEqual(Double(icon?.maxY ?? -9), 33, accuracy: 1)
    }

    func testAppOnFireKeepsTheProportionsOfAnIconThatIsNotSquare() {
        // A page two thirds as wide as it is tall, as the icon of a file is.
        let page = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { _ in
            NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill()
            NSRect(x: 16, y: 8, width: 32, height: 48).fill()
            return true
        }
        // It is 12 points tall and 8 wide: columns 10 to 25 of 36, and rows 10 to 33 of 44.
        let icon = bounds(of: burning(2, icon: page), where: isBlue)
        XCTAssertEqual(Double(icon?.minX ?? -9), 10, accuracy: 1)
        XCTAssertEqual(Double(icon?.maxX ?? -9), 25, accuracy: 1)
        XCTAssertEqual(Double(icon?.minY ?? -9), 10, accuracy: 1)
        XCTAssertEqual(Double(icon?.maxY ?? -9), 33, accuracy: 1)
    }

    func testAppOnFireOutlinesTheIconInTheColorOfTheBarsText() {
        // One pixel left of the icon, halfway down it.
        let onDark = pixels(of: burning(2, isDarkBar: true)).at(5, 22)
        XCTAssertGreaterThan(onDark.a, 180)
        XCTAssertGreaterThan(min(onDark.r, onDark.g, onDark.b), 180)
        let onLight = pixels(of: burning(2, isDarkBar: false)).at(5, 22)
        XCTAssertGreaterThan(onLight.a, 180)
        XCTAssertLessThan(max(onLight.r, onLight.g, onLight.b), 60)
    }

    func testAppOnFireFlamesGrowAndReddenFromSuspectToCulprit() {
        // The left tongue is over the icon's fifth point, which is column 10.
        func rows(_ image: NSImage) -> Int {
            let map = pixels(of: image)
            return (0..<9).filter { map.at(10, $0).a > 128 }.count
        }
        let suspect = burning(1), culprit = burning(2)
        XCTAssertGreaterThan(rows(suspect), 0)
        XCTAssertGreaterThan(rows(culprit), rows(suspect))
        let amber = pixels(of: suspect).at(10, 8), red = pixels(of: culprit).at(10, 8)
        XCTAssertGreaterThan(amber.g, 120)
        XCTAssertLessThan(amber.b, 60)
        XCTAssertGreaterThan(red.r, 200)
        XCTAssertLessThan(red.g, 100)
    }

    func testAppOnFireIsTheSameOnBothSidesOfItsMiddle() {
        let map = pixels(of: burning(2))
        for y in 0..<map.height {
            for x in 0..<map.width / 2 {
                XCTAssertEqual(Double(map.at(x, y).a), Double(map.at(map.width - 1 - x, y).a), accuracy: 12, "column \(x), row \(y)")
            }
        }
    }
}
