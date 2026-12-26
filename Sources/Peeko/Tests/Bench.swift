@testable import PeekoCore
import AVFoundation

/// 점검에서만 재생기를 직접 본다.
extension MovieModel {
    var player: AVPlayer { deck.bench.film }
    var facePlayer: AVPlayer? { deck.bench.face }
}
