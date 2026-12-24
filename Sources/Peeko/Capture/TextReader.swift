@preconcurrency import Vision

/// macOS의 글자 인식은 코어 수만큼 한꺼번에 돌면 서로 기다리다 영영 멈춘다.
/// 앱의 모든 인식이 이 줄에 서서 한 번에 둘까지만 돈다. 기다리는 동안 다른 일의 스레드를 붙잡지 않는다.
enum TextReader {
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "peeko.text"; q.maxConcurrentOperationCount = 2
        return q
    }()
    /// 기록을 훑는 일처럼 급하지 않으면 later로 불러 뒤로 미룬다.
    static func perform(_ requests: [VNRequest], on image: CGImage, later: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let op = BlockOperation { c.resume(with: Result { try VNImageRequestHandler(cgImage: image).perform(requests) }) }
            op.qualityOfService = later ? .utility : .userInitiated
            op.queuePriority = later ? .low : .normal
            queue.addOperation(op)
        }
    }
}
