import ScreenCaptureKit
import VideoToolbox

/// Keep only the most recent luminance sample. The stream is a latency
/// optimization; the controller also checks single snapshots on a timer.
private final class FrameSink: NSObject, SCStreamOutput, SCStreamDelegate {
    let samples: AsyncStream<PageSample>
    private let continuation: AsyncStream<PageSample>.Continuation

    override init() {
        (samples, continuation) = AsyncStream.makeStream(
            of: PageSample.self, bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        continuation.finish()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
            let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let status = info.first?[.status] as? Int, SCFrameStatus(rawValue: status) == .complete,
            let pixels = buffer.imageBuffer
        else { return }
        var frame: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &frame) == noErr,
            let frame, let sample = try? PageSample(frame)
        else { return }
        continuation.yield(sample)
    }
}

extension WindowTarget {
    public func monitorChanges(_ receive: @escaping @MainActor (PageSample) -> Void) async throws {
        let (filter, config) = try await captureSetup(maxDimension: PageSample.previewDimension)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 3
        config.capturesAudio = false
        let sink = FrameSink()
        let stream = SCStream(filter: filter, configuration: config, delegate: sink)
        try stream.addStreamOutput(
            sink, type: .screen,
            sampleHandlerQueue: DispatchQueue(label: "local.otrans.window", qos: .userInteractive))
        try Task.checkCancellation()
        try await stream.startCapture()
        for await sample in sink.samples {
            if Task.isCancelled { break }
            await receive(sample)
        }
        try await stream.stopCapture()
    }
}
