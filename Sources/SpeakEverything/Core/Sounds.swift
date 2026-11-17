import AppKit

/// Subtle built-in macOS sounds for start / stop / cancel feedback.
enum Sounds {
    private static var cache: [String: NSSound] = [:]

    static func start() { play("Tink", volume: 0.25) }
    static func stop() { play("Pop", volume: 0.2) }
    static func cancel() { play("Bottle", volume: 0.2) }

    private static func play(_ name: String, volume: Float) {
        let sound = cache[name] ?? NSSound(named: NSSound.Name(name))
        guard let sound else { return }
        cache[name] = sound
        sound.stop()
        sound.volume = volume
        sound.play()
    }
}
