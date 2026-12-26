import AVFoundation

/// 스레드를 붙잡는 일을 따로 하는 줄.
///
/// Swift의 비동기 작업은 코어 수만큼의 스레드를 나눠 쓴다. 소리와 영상을 읽는 함수는 다 읽을 때까지 스레드를 붙잡는데,
/// 코어 수만큼 한꺼번에 붙잡으면 macOS가 읽는 데 쓸 스레드까지 없어져 서로 기다리다 영영 멈춘다.
enum Apart {
    private static let queue = DispatchQueue(label: "peeko.apart", attributes: .concurrent)
    private struct Pass<T>: @unchecked Sendable { let it: T }
    static func run<T>(_ work: @escaping () -> T) async -> T {
        let work = Pass(it: work), qos: DispatchQoS = Task.currentPriority <= .utility ? .utility : .userInitiated
        return await withCheckedContinuation { (c: CheckedContinuation<Pass<T>, Never>) in
            queue.async(qos: qos) { c.resume(returning: Pass(it: autoreleasepool { work.it() })) }
        }.it
    }
}

extension AVAssetReaderOutput {
    /// 다음 것을 읽는다. 기다리는 동안 다른 일의 스레드를 붙잡지 않는다.
    func next() async -> CMSampleBuffer? { await Apart.run { self.copyNextSampleBuffer() } }
}
