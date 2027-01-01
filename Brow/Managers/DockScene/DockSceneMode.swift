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
        dock: DockState?, isOnScreen: Bool, pointerOnDock: Bool, scenePlaying: Bool,
        reduceMotion: Bool, lowPower: Bool
    ) -> DockSceneMode {
        guard dock != nil, isOnScreen else { return .hidden }
        if reduceMotion || lowPower { return .still }
        return pointerOnDock || scenePlaying ? .moving : .still
    }
}
