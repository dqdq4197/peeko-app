import AVFoundation

/// 찍는 스트림을 갈아탈 때 소리를 빈틈없이 잇는다. 새 스트림의 소리가 이전 소리의 끝에 닿을 때까지 이전 것을 쓰고, 겹친 앞부분은 잘라 낸다.
/// macOS는 새 스트림의 처음 얼마쯤을 무음으로 보내므로 그만큼은 이전 것을 쓴다.
/// 녹화하는 큐에서만 만진다.
struct SoundSeam {
    /// 지금 쓰는 소리를 보내는 스트림.
    private(set) var voice: ObjectIdentifier?
    /// 새 스트림의 소리를 믿기까지 기다리는 시간.
    var warm = CMTime(value: 15, timescale: 100)
    private var end = CMTime.invalid, began = CMTime.invalid, waiting: [CMSampleBuffer] = []

    /// 파일에 적을 소리를 차례대로 돌려준다. current는 앞으로 쓸 스트림이다.
    mutating func take(_ s: CMSampleBuffer, from: ObjectIdentifier, current: ObjectIdentifier) -> [CMSampleBuffer] {
        if voice == nil { voice = current }
        if from == voice {
            let out = push(s)
            return voice == current ? out : out + join(current)
        }
        guard from == current else { return [] }
        if !began.isValid { began = s.presentationTimeStamp }
        waiting.append(s)
        return join(current)
    }
    /// 이전 스트림을 끈다. 아직 닿지 못했으면 있는 것부터 잇는다.
    mutating func leave(for current: ObjectIdentifier) -> [CMSampleBuffer] {
        guard voice != current else { return [] }
        voice = current
        defer { waiting = []; began = .invalid }
        return waiting.flatMap { push($0) }
    }
    private mutating func join(_ current: ObjectIdentifier) -> [CMSampleBuffer] {
        guard end.isValid else { return leave(for: current) }
        waiting.removeAll { Self.end($0) <= end }
        guard began.isValid, end >= began + warm, let first = waiting.first, first.presentationTimeStamp <= end + CMTime(value: 1, timescale: 2000) else { return [] }
        return leave(for: current)
    }
    private mutating func push(_ s: CMSampleBuffer) -> [CMSampleBuffer] {
        let stop = Self.end(s)
        guard end.isValid else { end = stop; return [s] }
        guard stop > end else { return [] }
        let over = (end - s.presentationTimeStamp).seconds
        // 시각의 잔떨림은 겹친 것으로 보지 않는다.
        guard over > 0.0005 else { end = stop; return [s] }
        guard let rate = s.formatDescription?.audioStreamBasicDescription?.mSampleRate, let cut = Self.tail(s, dropping: Int((over * rate).rounded())) else { return [] }
        end = stop
        return [cut]
    }
    private static func end(_ s: CMSampleBuffer) -> CMTime { s.presentationTimeStamp + s.duration }

    /// 앞의 n개를 뺀 소리. 채널이 따로 담긴 소리는 macOS가 나눠 주지 않아 직접 옮긴다.
    static func tail(_ s: CMSampleBuffer, dropping n: Int) -> CMSampleBuffer? {
        guard n > 0 else { return s }
        guard let f = s.formatDescription, var asbd = f.audioStreamBasicDescription, s.numSamples > n, asbd.mBytesPerFrame > 0 else { return nil }
        let frame = Int(asbd.mBytesPerFrame), left = s.numSamples - n
        return try? s.withAudioBufferList { list, _ -> CMSampleBuffer? in
            let out = AudioBufferList.allocate(maximumBuffers: list.count); defer { free(out.unsafeMutablePointer) }
            for i in 0..<list.count {
                guard let d = list[i].mData, Int(list[i].mDataByteSize) >= (n + left) * frame else { return nil }
                out[i] = AudioBuffer(mNumberChannels: list[i].mNumberChannels, mDataByteSize: UInt32(left * frame), mData: d + n * frame)
            }
            var format: CMAudioFormatDescription?, made: CMSampleBuffer?
            guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr else { return nil }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)),
                                            presentationTimeStamp: s.presentationTimeStamp + CMTime(value: CMTimeValue(n), timescale: CMTimeScale(asbd.mSampleRate)), decodeTimeStamp: .invalid)
            guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format ?? f, sampleCount: left,
                                       sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &made) == noErr, let made,
                  CMSampleBufferSetDataBufferFromAudioBufferList(made, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: out.unsafePointer) == noErr else { return nil }
            return made
        }
    }
}
