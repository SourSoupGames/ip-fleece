import SpriteKit
import SwiftUI
import UIKit

/// The info page: a thank-you note whose letters are little physics bodies. They jiggle on springs with
/// a hand-drawn boil and lean with tilt; a shake drops them under real gravity (shake again, or double
/// tap, to put them back), and a finger pushes them around. Shown full screen, so dragging letters can't
/// swipe it away. VoiceOver reads the whole note and gets named actions for scatter and put back.
struct InfoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(MotionSource.self) private var motion
    @State private var scene: LetterScene?

    var body: some View {
        ZStack {
            Color.fleeceBackground.ignoresSafeArea()
            if let scene {
                SpriteView(scene: scene)
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(LetterScene.paragraphs.map(\.text).joined(separator: " "))
                    .accessibilityAction(named: "Scatter the letters") { scene.scatter() }
                    .accessibilityAction(named: "Put the letters back") { scene.reassemble() }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button("Done") {
                dismiss()
            }
            .font(.fleeceLabel(.headline, weight: .semibold))
            .foregroundStyle(Color.fleeceInk)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .buttonStyle(FleecePressStyle())
        }
        .onAppear {
            if scene == nil {
                scene = makeScene()
            }
        }
        .onChange(of: colorScheme) {
            scene = makeScene()
        }
        .onChange(of: reduceMotion) {
            scene?.reduceMotion = reduceMotion
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            motion.start()
            do {
                try await Task.sleep(for: .seconds(86_400))
            } catch {
                // Cancelled: the page closed or the app went to the background.
            }
            motion.stop()
        }
    }

    private func makeScene() -> LetterScene {
        let isDark = colorScheme == .dark
        let scene = LetterScene(size: CGSize(width: 390, height: 844))
        scene.scaleMode = .resizeFill
        scene.backgroundColor = isDark ? Palette.forest : Palette.paper
        scene.inkColor = isDark ? Palette.paper : Palette.forest
        // Purple passes 4.5:1 on paper; on forest it doesn't, so the name turns orange at night.
        scene.accentColor = isDark ? Palette.orange : Palette.purple
        scene.reduceMotion = reduceMotion
        scene.motion = motion
        return scene
    }
}

/// The letters. Assembled, each letter is pulled to its home by a spring-damper applied to its velocity
/// (so the units never depend on SpriteKit's mass scale), which makes them wobble like rubber.
/// Scattered, the springs let go, gravity follows the device and letters collide with each other.
final class LetterScene: SKScene {
    struct Paragraph {
        enum Style { case title, body, name }
        var text: String
        var style: Style
    }

    static let paragraphs = [
        Paragraph(text: "thank you for downloading fleece.", style: .title),
        Paragraph(text: "it's a little home for unfinished songs.", style: .body),
        Paragraph(text: "if you like it, please consider supporting me by listening to my music.", style: .body),
        Paragraph(text: "Luke Haney", style: .name),
    ]

    var inkColor = Palette.forest
    var accentColor = Palette.purple
    var reduceMotion = false
    weak var motion: MotionSource?

    private struct Letter {
        let node: SKSpriteNode
        var home: CGPoint
        /// The current boil: a tiny offset and tilt, re-rolled a few times a second.
        var boil: CGVector = .zero
        var boilAngle: CGFloat = 0
    }

    private static let letterCategory: UInt32 = 1
    private static let edgeCategory: UInt32 = 2

    private var letters: [Letter] = []
    private var isScattered = false
    private var lastUpdate: TimeInterval?
    private var lastTouch: (point: CGPoint, time: TimeInterval)?
    private var nextBoil: TimeInterval = 0
    /// After a shake toggles, ignore the rest of that same shake.
    private var shakeCooldownUntil: TimeInterval = 0
    private var textureCache: [String: SKTexture] = [:]

    // MARK: - Lifecycle

    override func didMove(to view: SKView) {
        physicsWorld.gravity = .zero
        if letters.isEmpty {
            buildLetters()
        }
        updateEdges()
        layoutHomes(snap: true)
    }

    override func didChangeSize(_ oldSize: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        updateEdges()
        layoutHomes(snap: !isScattered && lastUpdate == nil)
    }

    /// Walls round the screen, so scattered letters stay on it.
    private func updateEdges() {
        guard size.width > 0, size.height > 0 else { return }
        let edge = SKPhysicsBody(edgeLoopFrom: CGRect(origin: .zero, size: size))
        edge.categoryBitMask = Self.edgeCategory
        physicsBody = edge
    }

    // MARK: - Building

    private func uiFont(for style: Paragraph.Style) -> UIFont {
        switch style {
        case .title:
            let base = UIFont.systemFont(ofSize: 30, weight: .regular)
            let serif = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
            return UIFont(descriptor: serif.withSymbolicTraits(.traitItalic) ?? serif, size: 30)
        case .body:
            let base = UIFont.systemFont(ofSize: 22, weight: .medium)
            return UIFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: 22)
        case .name:
            let base = UIFont.systemFont(ofSize: 38, weight: .heavy)
            return UIFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: 38)
        }
    }

    private func texture(for character: Character, font: UIFont, color: UIColor) -> SKTexture {
        let key = "\(character)|\(font.fontName)|\(font.pointSize)|\(color.description)"
        if let cached = textureCache[key] { return cached }
        let string = NSAttributedString(string: String(character), attributes: [.font: font, .foregroundColor: color])
        let measured = string.size()
        let size = CGSize(width: max(1, ceil(measured.width)), height: max(1, ceil(measured.height)))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            string.draw(at: .zero)
        }
        let texture = SKTexture(image: image)
        textureCache[key] = texture
        return texture
    }

    private func buildLetters() {
        for paragraph in Self.paragraphs {
            let font = uiFont(for: paragraph.style)
            let color = paragraph.style == .name ? accentColor : inkColor
            for character in paragraph.text where !character.isWhitespace {
                let node = SKSpriteNode(texture: texture(for: character, font: font, color: color))
                let body = SKPhysicsBody(rectangleOf: CGSize(width: max(4, node.size.width * 0.8),
                                                             height: max(4, font.lineHeight * 0.55)))
                body.categoryBitMask = Self.letterCategory
                body.collisionBitMask = Self.edgeCategory
                body.affectedByGravity = true
                body.restitution = 0.3
                body.friction = 0.4
                body.linearDamping = 0.6
                body.angularDamping = 0.6
                node.physicsBody = body
                addChild(node)
                letters.append(Letter(node: node, home: .zero))
            }
        }
    }

    /// Wraps each paragraph to the width and centres the whole note. Letters are matched to their
    /// characters in build order, so this must walk the text the same way `buildLetters` does.
    private func layoutHomes(snap: Bool) {
        guard !letters.isEmpty, size.width > 0 else { return }
        let maxWidth = size.width - 56
        struct Line { var characters: [(Character, CGFloat)]; var width: CGFloat; var height: CGFloat }
        var blocks: [[Line]] = []
        for paragraph in Self.paragraphs {
            let font = uiFont(for: paragraph.style)
            func advance(_ text: String) -> CGFloat {
                NSAttributedString(string: text, attributes: [.font: font]).size().width
            }
            let space = advance(" ")
            var lines: [Line] = []
            var current = Line(characters: [], width: 0, height: font.lineHeight)
            for word in paragraph.text.split(separator: " ") {
                let widths = word.map { (character: $0, width: advance(String($0))) }
                let wordWidth = widths.reduce(0) { $0 + $1.width }
                let needed = current.characters.isEmpty ? wordWidth : current.width + space + wordWidth
                if needed > maxWidth, !current.characters.isEmpty {
                    lines.append(current)
                    current = Line(characters: [], width: 0, height: font.lineHeight)
                }
                if !current.characters.isEmpty {
                    current.characters.append((" ", space))
                    current.width += space
                }
                for item in widths {
                    current.characters.append((item.character, item.width))
                    current.width += item.width
                }
            }
            if !current.characters.isEmpty {
                lines.append(current)
            }
            blocks.append(lines)
        }

        let paragraphGap: CGFloat = 22
        let total = blocks.flatMap { $0 }.reduce(0) { $0 + $1.height } + paragraphGap * CGFloat(max(0, blocks.count - 1))
        var y = size.height / 2 + total / 2 + 20
        var index = 0
        for (blockIndex, lines) in blocks.enumerated() {
            if blockIndex > 0 { y -= paragraphGap }
            for line in lines {
                y -= line.height
                var x = (size.width - line.width) / 2
                for (character, width) in line.characters {
                    defer { x += width }
                    guard !character.isWhitespace, index < letters.count else { continue }
                    letters[index].home = CGPoint(x: x + width / 2, y: y + line.height / 2)
                    if snap {
                        letters[index].node.position = letters[index].home
                        letters[index].node.zRotation = 0
                    }
                    index += 1
                }
            }
        }
    }

    // MARK: - Scatter

    func scatter() {
        guard !isScattered else { return }
        isScattered = true
        for letter in letters {
            guard let body = letter.node.physicsBody else { continue }
            body.collisionBitMask = Self.letterCategory | Self.edgeCategory
            body.linearDamping = 0.1
            body.angularDamping = 0.2
            body.velocity = CGVector(dx: CGFloat.random(in: -140...140), dy: CGFloat.random(in: -60...160))
            body.angularVelocity = CGFloat.random(in: -4...4)
        }
    }

    func reassemble() {
        guard isScattered else { return }
        isScattered = false
        for letter in letters {
            guard let body = letter.node.physicsBody else { continue }
            // No letter-to-letter collisions while assembled, so neighbours never shove each other.
            body.collisionBitMask = Self.edgeCategory
            body.linearDamping = 0.6
            body.angularDamping = 0.6
        }
    }

    // MARK: - Frame

    override func update(_ currentTime: TimeInterval) {
        let dt = min(max(currentTime - (lastUpdate ?? currentTime), 0), 1.0 / 30)
        lastUpdate = currentTime
        let reading = motion?.latest
        let gravity = reading.map { CGVector(dx: $0.gravity.x, dy: $0.gravity.y) } ?? CGVector(dx: 0, dy: -1)

        if let shake = reading?.userAcceleration, currentTime >= shakeCooldownUntil,
           (shake.x * shake.x + shake.y * shake.y + shake.z * shake.z).squareRoot() > 1.8 {
            shakeCooldownUntil = currentTime + 1.2
            if isScattered {
                reassemble()
            } else {
                scatter()
            }
        }

        guard isScattered else {
            physicsWorld.gravity = .zero
            if !reduceMotion, currentTime >= nextBoil {
                // About six re-rolls a second, like hand-drawn line boil.
                nextBoil = currentTime + 1.0 / 6
                for index in letters.indices {
                    letters[index].boil = CGVector(dx: CGFloat.random(in: -1.6...1.6), dy: CGFloat.random(in: -1.6...1.6))
                    letters[index].boilAngle = CGFloat.random(in: -0.06...0.06)
                }
            }
            springLetters(dt: dt, lean: reduceMotion ? 0 : gravity.dx * 22)
            return
        }
        physicsWorld.gravity = CGVector(dx: gravity.dx * 9.8, dy: gravity.dy * 9.8)
    }

    /// An underdamped spring towards home, plus a small lean with tilt, and an upright righting torque.
    private func springLetters(dt: TimeInterval, lean: CGFloat) {
        let stiffness: CGFloat = 140, damping: CGFloat = 11
        let turnStiffness: CGFloat = 90, turnDamping: CGFloat = 9
        let step = CGFloat(dt)
        for letter in letters {
            guard let body = letter.node.physicsBody else { continue }
            let position = letter.node.position
            let target = CGPoint(x: letter.home.x + lean + letter.boil.dx, y: letter.home.y + letter.boil.dy)
            let ax = stiffness * (target.x - position.x) - damping * body.velocity.dx
            let ay = stiffness * (target.y - position.y) - damping * body.velocity.dy
            body.velocity = CGVector(dx: body.velocity.dx + ax * step, dy: body.velocity.dy + ay * step)
            let turn = -turnStiffness * (letter.node.zRotation - letter.boilAngle) - turnDamping * body.angularVelocity
            body.angularVelocity += turn * step
        }
    }

    // MARK: - Touch

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        lastTouch = (touch.location(in: self), touch.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        defer { lastTouch = (point, touch.timestamp) }
        guard let last = lastTouch else { return }
        let dt = max(touch.timestamp - last.time, 1.0 / 120)
        let push = CGVector(dx: (point.x - last.point.x) / CGFloat(dt), dy: (point.y - last.point.y) / CGFloat(dt))
        let radius: CGFloat = 56
        for letter in letters {
            guard let body = letter.node.physicsBody else { continue }
            let dx = letter.node.position.x - point.x, dy = letter.node.position.y - point.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance < radius else { continue }
            let falloff = 1 - distance / radius
            body.velocity = CGVector(dx: body.velocity.dx + push.dx * 0.6 * falloff,
                                     dy: body.velocity.dy + push.dy * 0.6 * falloff)
            body.angularVelocity += CGFloat.random(in: -2...2) * falloff
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastTouch = nil
        if touches.first?.tapCount == 2 {
            reassemble()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastTouch = nil
    }
}
