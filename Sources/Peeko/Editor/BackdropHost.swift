import AppKit
import SwiftUI

/// 배경 패널이 다루는 것. 이미지 편집기와 동영상 편집기가 같은 패널을 쓴다.
@MainActor
protocol BackdropHost: ObservableObject {
    var stage: Stage { get }
    func changeStage(_ change: (inout Stage) -> Void)
    var renderer: Renderer { get }
    /// 배경에 올릴 그림.
    var canvasDrawing: Drawing { get }
    var pictures: [String] { get set }
    var presets: PresetStore { get }
    var popup: PopupState { get }
    /// 움직이는 화면에서는 둘레를 살펴 맞추는 일을 하지 않는다.
    var moves: Bool { get }
    /// 누르기 전에 화면에만 비춰 본다. nil이면 되돌린다.
    func glance(_ stage: Stage?)
}

extension BackdropHost {
    func glance(_ stage: Stage?) {}
    /// 사진을 보관하고 배경으로 쓴다.
    func usePicture(_ url: URL) {
        // 패널 위에 놓은 음악 파일도 창에 놓은 것과 같게 받는다.
        if let m = self as? MovieModel, MusicStore.canAdd(url) { m.addSound(url); return }
        Task {
            guard let name = await Task.detached(operation: { PictureStore.add(url) }).value else { HUD.show(L("이 사진을 읽을 수 없습니다")); return }
            pictures = PictureStore.all()
            changeStage { $0.picture = name; $0.backdrop = Stage.picked }
        }
    }
    func removePicture(_ name: String) {
        // 담아 둔 설정이 빈 배경이 되지 않게 한다.
        if presets.presets.contains(where: { $0.stage.backdrop == Stage.picked && $0.stage.picture == name }) { HUD.show(L("내 설정에서 쓰는 사진입니다")); return }
        PictureStore.remove(name)
        pictures = PictureStore.all()
    }
    /// 여기서 쓸 수 있는 설정만 남긴다.
    func fitted(_ s: Stage) -> Stage {
        var s = s
        guard moves else { s.fills = nil; return s }
        s.balance = false; s.inset = 0
        // 비율을 골랐으면 방식도 늘 적어 둔다. 적혀 있지 않은 것은 배경이 있을 때만 비율을 쓰던 예전 설정이다.
        s.fills = s.ratio == nil ? nil : s.fills ?? false
        return s
    }
    func thumb(_ stage: Stage, size: CGSize, whole: Bool = false) -> CGImage? { renderer.thumb(canvasDrawing, fitted(stage), size: size, whole: whole) }
}

extension Editor: BackdropHost {
    var stage: Stage { drawing.stage }
    func changeStage(_ change: (inout Stage) -> Void) { changeBackdrop { change(&$0.stage) } }
    var canvasDrawing: Drawing { drawing }
    var moves: Bool { false }
    func glance(_ stage: Stage?) { look(stage.map { .stage($0) }) }
}
