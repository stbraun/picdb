// CLIP's text tokenizer, taken over from ImageSearch.

import Foundation

/// CLIP's byte-level BPE tokenizer: the same token IDs as OpenAI's `SimpleTokenizer` and
/// open_clip's tokenizer, which MobileCLIP uses.
///
/// Files: `vocab.json` and `merges.txt` from OpenAI's CLIP ViT-B/32 repository (MIT licence),
/// installed by `make content-models`.
///
/// Differences to the Python original: `ftfy` text repair isn't applied (it only changes
/// mis-encoded text) and HTML entities aren't unescaped. Neither matters for typed queries.
struct CLIPTokenizer: Sendable {
    static let contextLength = 77
    static let startOfText: Int32 = 49406
    static let endOfText: Int32 = 49407

    private let vocabulary: [String: Int32]
    /// Merge rank by pair, lower merges first. Key: "left right".
    private let mergeRanks: [String: Int]

    /// Loads the files installed by `make content-models`.
    static func installed() throws -> CLIPTokenizer {
        let folder = EmbeddingModel.folder.appending(path: "CLIP-Tokenizer")
        return try CLIPTokenizer(
            vocabulary: Data(contentsOf: folder.appending(path: "vocab.json")),
            merges: String(contentsOf: folder.appending(path: "merges.txt"), encoding: .utf8))
    }

    init(vocabulary: Data, merges: String) throws {
        guard let vocab = try? JSONDecoder().decode([String: Int32].self, from: vocabulary),
              vocab["<|endoftext|>"] == Self.endOfText
        else { throw PicDBError.contentSearch("The files for the content filter are damaged. "
                + "Move CLIP-Tokenizer to the Trash and run “make content-models” again.") }
        self.vocabulary = vocab
        var ranks: [String: Int] = [:]
        // The first line is a "#version" header. CLIP uses the first 49152 - 256 - 2 merges.
        let lines = merges.split(separator: "\n", omittingEmptySubsequences: true).dropFirst().prefix(48_894)
        for (rank, line) in lines.enumerated() where ranks[String(line)] == nil { ranks[String(line)] = rank }
        guard ranks.count > 40_000 else { throw PicDBError.contentSearch("The files for the content filter are damaged. "
                + "Move CLIP-Tokenizer to the Trash and run “make content-models” again.") }
        mergeRanks = ranks
    }

    /// Token IDs: start token, the text's tokens, end token, zero padding to `contextLength`.
    /// Text that is too long is truncated, keeping the end token.
    func encode(_ text: String) -> [Int32] {
        var tokens = [Self.startOfText] + tokenize(text)
        if tokens.count > Self.contextLength - 1 { tokens.removeLast(tokens.count - (Self.contextLength - 1)) }
        tokens.append(Self.endOfText)
        return tokens + Array(repeating: 0, count: Self.contextLength - tokens.count)
    }

    /// The text's token IDs, without start, end or padding.
    func tokenize(_ text: String) -> [Int32] {
        let cleaned = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        var ids: [Int32] = []
        for match in cleaned.matches(of: Self.pattern) {
            let encoded = String(match.output).utf8.map { Self.byteEncoder[Int($0)] }
            for piece in bpe(encoded) {
                if let id = vocabulary[piece] { ids.append(id) }
            }
        }
        return ids
    }

    /// The pre-tokenization pattern of CLIP's `SimpleTokenizer`.
    nonisolated(unsafe) private static let pattern =
        /<\|startoftext\|>|<\|endoftext\|>|'s|'t|'re|'ve|'m|'ll|'d|\p{L}+|\p{N}|[^\s\p{L}\p{N}]+/.ignoresCase()

    /// GPT-2's reversible byte → printable character map: printable Latin-1 bytes map to themselves,
    /// the others to U+0100 onwards.
    private static let byteEncoder: [String] = {
        let printable = Set(Array(33...126) + Array(161...172) + Array(174...255))
        var next = 256
        return (0..<256).map { byte in
            if printable.contains(byte) { return String(UnicodeScalar(UInt8(byte))) }
            defer { next += 1 }
            return String(UnicodeScalar(UInt16(next))!)
        }
    }()

    /// Byte-pair merges of one pre-token, given as byte-encoded characters. The last symbol carries
    /// the end-of-word marker `</w>`.
    private func bpe(_ characters: [String]) -> [String] {
        guard var word = characters.isEmpty ? nil : characters else { return [] }
        word[word.count - 1] += "</w>"
        while word.count > 1 {
            var best: (rank: Int, index: Int)?
            for i in 0..<(word.count - 1) {
                if let rank = mergeRanks[word[i] + " " + word[i + 1]], rank < (best?.rank ?? .max) {
                    best = (rank, i)
                }
            }
            guard let best else { break }
            // Merge every occurrence of the best pair, left to right.
            let left = word[best.index], right = word[best.index + 1]
            var merged: [String] = []
            merged.reserveCapacity(word.count)
            var i = 0
            while i < word.count {
                if i < word.count - 1, word[i] == left, word[i + 1] == right {
                    merged.append(left + right)
                    i += 2
                } else {
                    merged.append(word[i])
                    i += 1
                }
            }
            word = merged
        }
        return word
    }
}
