import Foundation
import SwiftUI

#if DEBUG
/// Debug step for lane study-board-zones (docs/lanes/study-board-zones.md):
///   board-zones   make a Matthew board with two zones (one written on, ink past its edge) and Book
///                 notes, and open it; with WOL_SNAPSHOT the page is drawn as library-page.png.
/// Only in a debug copy with a scratch store (WOL_STORE_DIR).
extension DebugScene {
    static func boardZonesStep(_ step: String, _ model: AppModel) async -> Bool {
        if step == "board-massive" { return massiveBoardStep(model) }
        if step == "board-open" {
            // The study's first board, opened as it stands (a store the massive board was built in before): the
            // speed meter marks when it was asked for, and the board page marks when it was first drawn.
            guard Store.isScratch, let board = model.actions.studyBoards().first else { print("board-open: no board"); return true }
            SpeedMeter.mark("board-open")
            model.libraryOpening = .studyBoard(board.uid)
            return true
        }
        guard step == "board-zones" else { return false }
        guard Store.isScratch else { print("board-zones: only in a scratch study (WOL_STORE_DIR)"); return true }
        do {
            let actions = model.actions
            let board = try actions.createStudyBoard(title: "The King Has Come", book: "Matthew")
            let birth = try actions.addBoardZone(board, title: "Birth", chapters: [1, 2], x: 40, y: 40, width: 300, height: 200)
            _ = try actions.addBoardZone(board, title: "Sermon on the Mount", chapters: [5, 6, 7], x: 380, y: 40, width: 300, height: 220)
            var wave: [[Double]] = []
            for i in 0..<40 {
                let x: Double = 30 + Double(i) * 6, y: Double = 80 + sin(Double(i) / 4) * 30
                wave.append([x, y, 0.5])
            }
            let past: [[Double]] = [[200, 150, 0.5], [260, 190, 0.5], [330, 240, 0.5]]  // runs past the zone's edge
            let ink = DrawingData(width: 300, height: 200, paper: DrawingFormat.zonePaper, strokes: [
                DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: wave),
                DrawingData.Stroke(tool: "pen", color: "red", size: 5, points: past),
            ])
            try actions.writeLeaf(birth, page: UUID().uuidString.lowercased(), baseline: [], drawing: ink)
            let open = try actions.openAreaLeaf(board)
            try actions.writeLeaf(open, page: UUID().uuidString.lowercased(), baseline: [],
                                  drawing: DrawingData(width: 6000, height: 24000, paper: DrawingFormat.zonePaper, strokes: [
                                      .init(tool: "pen", color: "ink", size: 4, points: [[60, 520, 0.5], [400, 540, 0.5]])]))
            model.changed()
            model.libraryOpening = .studyBoard(board.uid)
            print("board-zones: board \(board.uid) zones \(actions.boardZones(board).count)")
        } catch {
            print("board-zones: \(error)")
        }
        return true
    }

    /// board-massive: the massive board (Model/MassiveBoardFixture.swift) at WOL_MASSIVE_SCALE (default 1),
    /// opened; WOL_BOARD_PAN_ZONE=<n> opens it scrolled to that zone (StudyBoardPage reads it).
    static func massiveBoardStep(_ model: AppModel) -> Bool {
        guard Store.isScratch else { print("board-massive: only in a scratch study (WOL_STORE_DIR)"); return true }
        let scale = Double(ProcessInfo.processInfo.environment["WOL_MASSIVE_SCALE"] ?? "") ?? 1
        do {
            let began = Date()
            let built = try MassiveBoard.build(model.actions, scale: scale)
            model.changed()
            model.libraryOpening = .studyBoard(built.board.uid)
            print(String(format: "board-massive: %d strokes in %.1f s", built.strokes, Date().timeIntervalSince(began)))
        } catch {
            print("board-massive: \(error)")
        }
        return true
    }
}
#endif
