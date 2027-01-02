//
//  DockSceneMode.swift
//  Brow
//

/// What the Dock scene does right now. Brow only draws again and again while `moving`.
enum DockSceneMode {
    case hidden
    case still
    case moving

    static func decide(
        dock: DockState?, isOnScreen: Bool, hidesItself: Bool, pointerOnDock: Bool, scenePlaying: Bool,
        reduceMotion: Bool, lowPower: Bool
    ) -> DockSceneMode {
        guard dock != nil, isOnScreen else { return .hidden }
        if reduceMotion || lowPower { return .still }
        // A Dock that hides itself is never up for long. Mission Control brings it up without the pointer.
        return hidesItself || pointerOnDock || scenePlaying ? .moving : .still
    }
}
