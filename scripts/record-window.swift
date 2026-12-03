// Records one window (video + that app's audio) with ScreenCaptureKit.
// usage: record <pid> <seconds> <out.mov>
import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    let writer: AVAssetWriter
    let video: AVAssetWriterInput
    let audio: AVAssetWriterInput
    var started = false
    var videoFrames = 0
    var audioBuffers = 0

    init(url: URL, width: Int, height: Int) throws {
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 20_000_000, AVVideoMaxKeyFrameIntervalKey: 60],
        ])
        video.expectsMediaDataInRealTime = true
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
        ])
        audio.expectsMediaDataInRealTime = true
        writer.add(video)
        writer.add(audio)
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid else { return }
        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            if !started {
                guard writer.startWriting() else { print("writer error:", writer.error ?? "?"); return }
                writer.startSession(atSourceTime: sb.presentationTimeStamp)
                started = true
                DistributedNotificationCenter.default().postNotificationName(Notification.Name("ACRemoteShowcaseGo"), object: nil, userInfo: nil, deliverImmediately: true)
                print("rolling")
            }
            if video.isReadyForMoreMediaData { video.append(sb); videoFrames += 1 }
        case .audio:
            guard started else { return }
            if audio.isReadyForMoreMediaData { audio.append(sb); audioBuffers += 1 }
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { print("stream stopped:", error) }
}

_ = NSApplication.shared   // connects to the window server (ScreenCaptureKit needs it in a CLI tool)
let args = CommandLine.arguments
guard args.count == 4, let pid = Int32(args[1]), let seconds = Double(args[2]) else {
    print("usage: record <pid> <seconds> <out.mov>"); exit(2)
}
let out = URL(fileURLWithPath: args[3])

let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
guard let window = content.windows.first(where: { $0.owningApplication?.processID == pid && $0.frame.width >= 500 }) else {
    print("window not found for pid \(pid)"); exit(1)
}
let scale = 2
let width = Int(window.frame.width) * scale, height = Int(window.frame.height) * scale
print("window \(window.windowID) \(window.frame) → \(width)x\(height)")

let config = SCStreamConfiguration()
config.width = width
config.height = height
config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
config.pixelFormat = kCVPixelFormatType_32BGRA
config.showsCursor = false
config.capturesAudio = true
config.sampleRate = 48_000
config.channelCount = 2
config.ignoreShadowsSingleWindow = true
config.queueDepth = 8

let recorder = try Recorder(url: out, width: width, height: height)
let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: recorder)
let q = DispatchQueue(label: "rec")
try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: q)
try stream.addStreamOutput(recorder, type: .audio, sampleHandlerQueue: q)
try await stream.startCapture()
try await Task.sleep(for: .seconds(seconds))
try await stream.stopCapture()
await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
    q.async {
        recorder.video.markAsFinished()
        recorder.audio.markAsFinished()
        recorder.writer.finishWriting { c.resume() }
    }
}
print("done: \(recorder.videoFrames) video frames, \(recorder.audioBuffers) audio buffers, status \(recorder.writer.status.rawValue)", recorder.writer.error ?? "")
