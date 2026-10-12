import Foundation
import zlib

/// Errors from the gzip helpers.
public enum GzipError: Error, Equatable, CustomStringConvertible {
    /// zlib returned an error code.
    case zlib(Int32, String)
    /// The input ended before the end of the gzip stream.
    case truncated

    /// A readable description.
    public var description: String {
        switch self {
        case .zlib(let code, let message): "zlib error \(code): \(message)"
        case .truncated: "The gzip stream is truncated"
        }
    }
}

/// Streams gzip-compressed bytes into a sink (docs/08 §6: `.mtrec` is gzip JSON Lines).
final class GzipCompressor {
    private let stream: UnsafeMutablePointer<z_stream>
    private var isFinished = false
    private let output: (Data) throws -> Void
    private static let chunkSize = 64 * 1024

    /// Creates a compressor that passes each compressed chunk to `output`.
    init(output: @escaping (Data) throws -> Void) throws {
        self.output = output
        stream = .allocate(capacity: 1)
        stream.initialize(to: z_stream())
        // windowBits 15 + 16 selects the gzip wrapper.
        let status = deflateInit2_(
            stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY,
            zlibVersion(), Int32(MemoryLayout<z_stream>.size)
        )
        guard status == Z_OK else {
            stream.deallocate()
            throw GzipError.zlib(status, "deflateInit2 failed")
        }
    }

    deinit {
        deflateEnd(stream)
        stream.deallocate()
    }

    /// Compresses `data`.
    func write(_ data: Data) throws {
        try run(data, flush: Z_NO_FLUSH)
    }

    /// Flushes the remaining output and writes the gzip trailer.
    func finish() throws {
        guard !isFinished else { return }
        isFinished = true
        try run(Data(), flush: Z_FINISH)
    }

    private func run(_ input: Data, flush: Int32) throws {
        var input = input
        let chunkSize = Self.chunkSize
        try input.withUnsafeMutableBytes { (inputBuffer: UnsafeMutableRawBufferPointer) in
            stream.pointee.next_in = inputBuffer.baseAddress?.assumingMemoryBound(to: Bytef.self)
            stream.pointee.avail_in = uInt(inputBuffer.count)
            var chunk = [UInt8](repeating: 0, count: chunkSize)
            repeat {
                let produced = try chunk.withUnsafeMutableBufferPointer { out -> Int in
                    stream.pointee.next_out = out.baseAddress
                    stream.pointee.avail_out = uInt(chunkSize)
                    let status = deflate(stream, flush)
                    guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else {
                        throw GzipError.zlib(status, "deflate failed")
                    }
                    return chunkSize - Int(stream.pointee.avail_out)
                }
                if produced > 0 {
                    try output(Data(chunk[0..<produced]))
                }
            } while stream.pointee.avail_out == 0
            stream.pointee.next_in = nil
        }
    }
}

/// One-shot gzip helpers.
public enum Gzip {
    /// Compresses `data` into a gzip stream.
    public static func compress(_ data: Data) throws -> Data {
        var result = Data()
        let compressor = try GzipCompressor { result.append($0) }
        try compressor.write(data)
        try compressor.finish()
        return result
    }

    /// Decompresses a gzip (or zlib) stream.
    public static func decompress(_ data: Data) throws -> Data {
        // zlib keeps a pointer to the stream, so it must not move: allocate it.
        let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        stream.initialize(to: z_stream())
        defer { stream.deallocate() }
        // windowBits 15 + 32 auto-detects the gzip or zlib wrapper.
        var status = inflateInit2_(stream, 15 + 32, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw GzipError.zlib(status, "inflateInit2 failed") }
        defer { inflateEnd(stream) }

        var input = data
        var result = Data()
        let chunkSize = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        try input.withUnsafeMutableBytes { (inputBuffer: UnsafeMutableRawBufferPointer) in
            stream.pointee.next_in = inputBuffer.baseAddress?.assumingMemoryBound(to: Bytef.self)
            stream.pointee.avail_in = uInt(inputBuffer.count)
            repeat {
                let produced = chunk.withUnsafeMutableBufferPointer { out -> Int in
                    stream.pointee.next_out = out.baseAddress
                    stream.pointee.avail_out = uInt(chunkSize)
                    status = inflate(stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.pointee.avail_out)
                }
                guard status == Z_OK || status == Z_STREAM_END else {
                    if status == Z_BUF_ERROR { throw GzipError.truncated }
                    throw GzipError.zlib(status, "inflate failed")
                }
                result.append(contentsOf: chunk[0..<produced])
                if status == Z_OK, stream.pointee.avail_in == 0, produced < chunkSize {
                    throw GzipError.truncated
                }
            } while status != Z_STREAM_END
        }
        return result
    }
}
