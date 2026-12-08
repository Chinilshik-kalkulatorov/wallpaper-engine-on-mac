import CoreGraphics
import Foundation
import ImageIO
import SceneHostKit
import Testing

extension HostProcessTests {
    /// scenehost-view as a separate client process: the PNG it writes, its exit status, and what
    /// happens to the host when the client is killed.
    @Suite(.serialized) struct ViewerProcess {
        struct Run {
            var status: Int32
            var output: String
        }

        private func runViewer(_ arguments: [String], timeout: TimeInterval = 30) throws -> Run {
            let process = Process()
            process.executableURL = TestSupport.viewer
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let deadline = Date().addingTimeInterval(timeout)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            _ = deadline
            return Run(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
        }

        private func pixels(ofPNG url: URL) throws -> (width: Int, height: Int, at: (Int, Int) -> PixelRGBA) {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let width = image.width, height = image.height
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let data = try #require(context.data)
            let copy = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
            // The bitmap's first row is the top row of the image.
            return (width, height, { x, y in
                let offset = (y * width + x) * 4
                return PixelRGBA(copy[offset], copy[offset + 1], copy[offset + 2], copy[offset + 3])
            })
        }

        @Test func headlessCaptureWritesTheFrameAsAPNG() throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let png = scratch.root.appendingPathComponent("frame.png")
            let run = try runViewer(["--host", TestSupport.testHost.path, "--item", scratch.item.path,
                                     "--size", "320x200", "--fps", "60", "--frames", "12", "--png", png.path,
                                     "--property", "topleft=1 0 1"])
            #expect(run.status == 0, "\(run.output)")
            #expect(run.output.contains("host: test-pattern 1, protocol 1"))
            #expect(run.output.contains("load: ok"))
            #expect(run.output.contains("topleft (color) = \"1 0 1\""))
            #expect(run.output.contains("host ended: ended on request"))
            #expect(run.output.contains("statistics: "))

            // "captured frame N": the PNG is that frame, so the bar is where N says.
            let match = try #require(run.output.range(of: #"captured frame (\d+)"#, options: .regularExpression))
            let number = try #require(Int64(run.output[match].split(separator: " ").last ?? ""))
            #expect(number >= 12)
            let image = try pixels(ofPNG: png)
            #expect(image.width == 320 && image.height == 200)
            let bar = Recorder.expectedBarX(frame: number, width: 320)
            func clear(_ a: Int, _ b: Int) -> Int { (a >= bar - 2 && a < bar + 10) ? b : a }
            let left = clear(40, 120), right = clear(200, 280)
            #expect(image.at(left, 50) == PixelRGBA(255, 0, 255), "top-left, overridden to magenta")
            #expect(image.at(right, 50) == green)
            #expect(image.at(left, 150) == blue)
            #expect(image.at(right, 150) == white)
            #expect(image.at(bar + 3, 100) == PixelRGBA(0, 0, 0), "the bar of frame \(number) at x \(bar)")
        }

        @Test func aLoadFailureIsExitStatusTwo() throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let png = scratch.root.appendingPathComponent("frame.png")
            let run = try runViewer(["--host", TestSupport.testHost.path, "--item", scratch.root.appendingPathComponent("missing").path,
                                     "--size", "320x200", "--frames", "3", "--png", png.path])
            #expect(run.status == 2, "\(run.output)")
            #expect(run.output.contains("load: FAILED (item folder not found"))
            #expect(!FileManager.default.fileExists(atPath: png.path))
        }

        @Test func aHostThatDiesIsExitStatusFour() throws {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let run = try runViewer(["--host", TestSupport.testHost.path, "--item", scratch.item.path,
                                     "--size", "320x200", "--fps", "60", "--frames", "100000",
                                     "--host-arg", "--fault", "--host-arg", "crash-after-frames=5"])
            #expect(run.status == 4, "\(run.output)")
            #expect(run.output.contains("crashed with signal 9"))
        }

        @Test func badArgumentsAreExitStatus64() throws {
            #expect(try runViewer(["--item", "/tmp"]).status == 64)
            #expect(try runViewer(["--host", "/x", "--item", "/tmp", "--size", "big"]).status == 64)
        }

        /// Starts a viewer that would run for a long time, waits until its host is up, kills the
        /// viewer with SIGKILL and returns the host's process id.
        private func killClient(hostFaults: [String], settle: TimeInterval) async throws -> Int32 {
            let scratch = try TestSupport.makeScratch()
            defer { try? FileManager.default.removeItem(at: scratch.root) }
            let process = Process()
            process.executableURL = TestSupport.viewer
            // The cache directory is inside the scratch directory: a killed viewer cannot remove a
            // temporary one of its own.
            process.arguments = ["--host", TestSupport.testHost.path, "--item", scratch.item.path, "--size", "128x96",
                                 "--fps", "30", "--frames", "100000000", "--timeout", "120",
                                 "--cache", scratch.root.appendingPathComponent("cache").path]
                + hostFaults.flatMap { ["--host-arg", "--fault", "--host-arg", $0] }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }

            // "host: test-pattern 1, protocol 1, pid 1234, ..." then "load: ok".
            let collected = Collected()
            pipe.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
            #expect(await TestSupport.waitUntil(timeout: 15) { collected.text.contains("load: ok") }, "\(collected.text)")
            pipe.fileHandleForReading.readabilityHandler = nil
            let text = collected.text
            let match = try #require(text.range(of: #"pid (\d+)"#, options: .regularExpression))
            let hostPID = try #require(Int32(text[match].dropFirst(4)))
            #expect(!TestSupport.processIsGone(hostPID))
            try await Task.sleep(nanoseconds: UInt64(settle * 1e9))

            kill(process.processIdentifier, SIGKILL)
            // Not waitUntilExit(): it spins the run loop of the calling thread, which after the
            // awaits above need not be the thread that started the process. Seen once on
            // 2026-11-18: the runner sat in waitUntilExit for over ten minutes, the viewer long gone.
            #expect(await TestSupport.waitUntil(timeout: 10) { !process.isRunning }, "the viewer did not end")
            #expect(process.terminationReason == .uncaughtSignal)
            return hostPID
        }

        /// The proof that a dead client leaves no host behind: nothing tells the host to quit, its
        /// standard input simply closes.
        @Test func killingTheClientWithSIGKILLEndsTheHost() async throws {
            let hostPID = try await killClient(hostFaults: [], settle: 0.5)
            #expect(await TestSupport.waitUntil(timeout: 3) { TestSupport.processIsGone(hostPID) },
                    "host \(hostPID) outlived its client")
        }

        /// The same with a host whose render thread is stuck, as with a scene script in an endless
        /// loop: the input is read on a thread of its own, so the host still leaves.
        @Test func killingTheClientEndsEvenAHungHost() async throws {
            let hostPID = try await killClient(hostFaults: ["hang-after-frames=3"], settle: 1.0)
            #expect(await TestSupport.waitUntil(timeout: 4) { TestSupport.processIsGone(hostPID) },
                    "hung host \(hostPID) outlived its client")
        }
    }
}

final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ more: Data) { lock.withLock { data.append(more) } }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
