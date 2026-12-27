/// A minimal SHA-256 (FIPS 180-4) for the conformance harness's pixel
/// digests. The library otherwise has no dependencies (ROADMAP M0), so the
/// hash the fixtures are keyed by is implemented here rather than pulled in.
///
/// Streaming: buffers input and processes 64-byte blocks; the round function
/// follows FIPS 180-4's a..h rotation exactly.

struct SHA256 {
    private var state: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]
    private var buffer: [UInt8] = []
    private var totalLen: UInt64 = 0

    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    private func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }

    mutating func update(_ data: [UInt8]) {
        totalLen += UInt64(data.count)
        buffer.append(contentsOf: data)
        while buffer.count >= 64 {
            processBlock(Array(buffer.prefix(64)))
            buffer.removeFirst(64)
        }
    }

    private mutating func processBlock(_ block: [UInt8]) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            w[i] = (UInt32(block[4 * i]) << 24) | (UInt32(block[4 * i + 1]) << 16)
                | (UInt32(block[4 * i + 2]) << 8) | UInt32(block[4 * i + 3])
        }
        for i in 16..<64 {
            let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]
        for i in 0..<64 {
            let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            let ch = (e & f) ^ (~e & g)
            let t1 = h &+ S1 &+ ch &+ Self.k[i] &+ w[i]
            let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let t2 = S0 &+ maj
            h = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
        }
        state[0] = state[0] &+ a; state[1] = state[1] &+ b
        state[2] = state[2] &+ c; state[3] = state[3] &+ d
        state[4] = state[4] &+ e; state[5] = state[5] &+ f
        state[6] = state[6] &+ g; state[7] = state[7] &+ h
    }

    mutating func finalize() -> [UInt8] {
        var message = buffer
        let bitLen = totalLen * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for i in (0..<8).reversed() { message.append(UInt8((bitLen >> (UInt64(i) * 8)) & 0xFF)) }
        var i = 0
        while i < message.count {
            processBlock(Array(message[i..<(i + 64)]))
            i += 64
        }
        var out: [UInt8] = []
        for word in state {
            out.append(UInt8((word >> 24) & 0xFF))
            out.append(UInt8((word >> 16) & 0xFF))
            out.append(UInt8((word >> 8) & 0xFF))
            out.append(UInt8(word & 0xFF))
        }
        return out
    }
}

/// The SHA-256 of a decoded image's pixels expanded to 16-bit RGBA, the value
/// the conformance fixtures are keyed by: a header with the dimensions, then
/// each row's 8-bit RGBA channels widened to 16 bits by repeating the byte.
public func pixelsSHA256(width: Int, height: Int, rgba8: [[UInt8]]) -> String {
    var hasher = SHA256()
    hasher.update(Array("RGBA16 \(width)x\(height)".utf8))
    for row in rgba8 {
        var wide = [UInt8](repeating: 0, count: row.count * 2)
        var i = 0
        while i < row.count {
            wide[2 * i] = row[i]
            wide[2 * i + 1] = row[i]
            i += 1
        }
        hasher.update(wide)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// The SHA-256 of a byte sequence, hex-encoded (M8: the APNG case canvases).
func sha256Hex(_ bytes: [UInt8]) -> String {
    var hasher = SHA256()
    hasher.update(bytes)
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}