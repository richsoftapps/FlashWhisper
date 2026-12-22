//
//  GigaAMRuntime.swift
//  FlashWhisper
//

import Accelerate
import CohereNanoKit
import CoreML
import Foundation

/// Runs GigaAM v4: a Core ML encoder, and around it the sound features and the
/// RNN-T decoder, which are small enough for plain Accelerate.
///
/// Written after the Swift sources in beshkenadze/gigaam-v4-coreml, which are
/// under the MIT license, © 2026 Aleksandr Beshkenadze. Added are word times, the vocabulary and reuse of
/// buffers.
nonisolated final class GigaAMRuntime {
    /// A piece of a word, and the encoder frame at which it was written.
    struct Token: Equatable {
        var id: Int
        var frame: Int
    }

    /// The most audio the encoder takes at once.
    static let windowSeconds = 30
    /// Length of one encoder frame.
    private static let frameSeconds = 0.04

    private static let sampleRate = 16_000
    private static let encoderFrames = 750
    private static let encoderSize = 768
    private static let hiddenSize = 320
    private static let blank = 1024
    /// Stops a decoder that got stuck; speech never comes near it.
    private static let tokensPerFrame = 10

    private let encoder: MLModel
    private let features: GigaAMFeatures
    private let pieces: [String]
    private let head: Head
    /// Built when the first vocabulary comes, and kept.
    private lazy var pieceTable = CohereVocabularyBooster.PieceTable(
        pieces: Array(repeating: "", count: Self.tableOffset + 1) + pieces.dropFirst()
    )
    /// The table takes the first five ids for control tokens, as in Cohere's
    /// models. GigaAM has words there, so its ids are moved up.
    private static let tableOffset = 5

    init(folder: URL, computeUnits: MLComputeUnits) async throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        encoder = try await MLModel.load(
            contentsOf: folder.appending(path: "Encoder.mlmodelc"), configuration: configuration
        )
        pieces = try JSONDecoder().decode([String].self, from: Data(contentsOf: folder.appending(path: "vocab.json")))
        guard pieces.count == Self.blank else { throw CocoaError(.fileReadCorruptFile) }
        head = try Head(folder: folder)
        features = try GigaAMFeatures()
    }

    /// The words said in up to `windowSeconds` of audio, with their times in it.
    func words(in samples: ArraySlice<Float>, vocabulary: [String]) throws -> [CohereAudio.TimedWord] {
        let (encoded, frames) = try encode(samples)
        guard let booster = CohereVocabularyBooster(words: vocabulary, table: pieceTable) else {
            return words(from: try decode(encoded, frames: frames, booster: nil).tokens)
        }
        let boosted = try decode(encoded, frames: frames, booster: booster)
        guard boosted.changed else { return words(from: boosted.tokens) }
        // The vocabulary changed something: only take over what sounds like
        // the text without it.
        let plain = try decode(encoded, frames: frames, booster: nil).tokens
        let merged = booster.merge(
            plain: plain.map { $0.id + Self.tableOffset }, boosted: boosted.tokens.map { $0.id + Self.tableOffset }
        ).map { $0 - Self.tableOffset }
        return words(from: Self.timed(merged, plain: plain, boosted: boosted.tokens))
    }

    // MARK: - Encoder

    private func encode(_ samples: ArraySlice<Float>) throws -> (encoded: [Float], frames: Int) {
        let input = try MLMultiArray(shape: [1, NSNumber(value: GigaAMFeatures.bands), 2999], dataType: .float32)
        let count = input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            features.write(samples, to: buffer, columns: 2999)
        }
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = NSNumber(value: count)
        let output = try encoder.prediction(from: MLDictionaryFeatureProvider(
            dictionary: ["features": input, "length": length]
        ))
        guard let encoded = output.featureValue(for: "encoded")?.multiArrayValue,
              encoded.dataType == .float16,
              encoded.shape.map(\.intValue) == [1, Self.encoderSize, Self.encoderFrames],
              let frames = output.featureValue(for: "encoded_len")?.multiArrayValue?[0].intValue,
              (0...Self.encoderFrames).contains(frames)
        else { throw CocoaError(.fileReadCorruptFile) }
        // One frame after the other, which is how the decoder reads them.
        var packed = [Float](repeating: 0, count: frames * Self.encoderSize)
        encoded.withUnsafeBufferPointer(ofType: Float16.self) { source in
            let row = encoded.strides[2].intValue, column = encoded.strides[1].intValue
            for frame in 0..<frames {
                for index in 0..<Self.encoderSize {
                    packed[frame * Self.encoderSize + index] = Float(source[frame * row + index * column])
                }
            }
        }
        return (packed, frames)
    }

    // MARK: - Decoder

    private func decode(
        _ encoded: [Float], frames: Int, booster: CohereVocabularyBooster?
    ) throws -> (tokens: [Token], changed: Bool) {
        var tokens: [Token] = []
        var state = Head.State()
        var boosting = CohereVocabularyBooster.State()
        // The scores, after room for the ids the piece table keeps free.
        var scores = [Float](repeating: -.infinity, count: Self.tableOffset + Self.blank + 1)
        var prediction = head.predict(after: nil, state: &state)
        for frame in 0..<frames {
            let audio = head.audio(encoded[(frame * Self.encoderSize)..<((frame + 1) * Self.encoderSize)])
            for _ in 0..<Self.tokensPerFrame {
                head.score(audio: audio, prediction: prediction, to: &scores, at: Self.tableOffset)
                let (index, value) = vDSP.indexOfMaximum(scores)
                var best = Int(index)
                guard value.isFinite else { throw CocoaError(.fileReadCorruptFile) }
                // Silence stays silence, whatever the vocabulary.
                if best == Self.tableOffset + Self.blank { break }
                if let booster { best = booster.choose(scores, best: best, state: &boosting) }
                let id = best - Self.tableOffset
                tokens.append(Token(id: id, frame: frame))
                prediction = head.predict(after: id, state: &state)
            }
        }
        return (tokens, boosting.changedToken)
    }

    /// `merged` with the times its tokens had where they came from.
    static func timed(_ merged: [Int], plain: [Token], boosted: [Token]) -> [Token] {
        var frames = [Int?](repeating: nil, count: merged.count)
        for source in [plain, boosted] {
            var isNew = [Bool](repeating: false, count: merged.count)
            var isGone = [Bool](repeating: false, count: source.count)
            for change in merged.difference(from: source.map(\.id)) {
                switch change {
                case .insert(let offset, _, _): isNew[offset] = true
                case .remove(let offset, _, _): isGone[offset] = true
                }
            }
            let kept = source.indices.filter { !isGone[$0] }
            for (index, origin) in zip(merged.indices.filter { !isNew[$0] }, kept) where frames[index] == nil {
                frames[index] = source[origin].frame
            }
        }
        var last = 0
        return zip(merged, frames).map { id, frame in
            last = max(last, frame ?? last)
            return Token(id: id, frame: last)
        }
    }

    private func words(from tokens: [Token]) -> [CohereAudio.TimedWord] {
        var words: [CohereAudio.TimedWord] = []
        var text = ""
        var first = 0, last = 0
        func flush() {
            guard !text.isEmpty else { return }
            words.append(CohereAudio.TimedWord(
                text: text, start: Double(first) * Self.frameSeconds, end: Double(last + 1) * Self.frameSeconds
            ))
            text = ""
        }
        for token in tokens where token.id > 0 {
            var piece = pieces[token.id][...]
            if piece.first == "\u{2581}" {
                flush()
                piece = piece.dropFirst()
            }
            if text.isEmpty { first = token.frame }
            text += piece
            // A closing mark may come much later than the word it follows.
            if piece.contains(where: { $0.isLetter || $0.isNumber }) || text.count == piece.count { last = token.frame }
        }
        flush()
        return words
    }
}

/// The decoder's networks: one LSTM layer over the text so far, and a joint
/// layer that scores the next token.
private nonisolated struct Head {
    struct State {
        var hidden = [Float](repeating: 0, count: Head.size)
        var cell = [Float](repeating: 0, count: Head.size)
    }

    private static let size = 320

    private struct Linear {
        let weights: [Float]
        let bias: [Float]

        func callAsFunction(_ input: UnsafeBufferPointer<Float>) -> [Float] {
            var output = bias
            output.withUnsafeMutableBufferPointer { write(input, to: $0.baseAddress!) }
            return output
        }

        func write(_ input: UnsafeBufferPointer<Float>, to output: UnsafeMutablePointer<Float>) {
            let count = vDSP_Length(bias.count)
            vDSP_mmul(weights, 1, input.baseAddress!, 1, output, 1, count, 1, vDSP_Length(input.count))
            vDSP_vadd(output, 1, bias, 1, output, 1, count)
        }
    }

    private struct Manifest: Decodable {
        struct Tensor: Decodable {
            let name: String
            let shape: [Int]
            let offset: Int
        }

        let tensors: [Tensor]
    }

    private let embeddings: [Float]
    private let input, recurrent, audioLayer, textLayer, output: Linear

    init(folder: URL) throws {
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: folder.appending(path: "gigaam.json"))
        )
        let data = try Data(contentsOf: folder.appending(path: "head.bin"))
        func tensor(_ name: String, _ shape: Int...) throws -> [Float] {
            let count = shape.reduce(1, *)
            guard let tensor = manifest.tensors.first(where: { $0.name == name }), tensor.shape == shape,
                  tensor.offset >= 0, tensor.offset + count * 4 <= data.count
            else { throw CocoaError(.fileReadCorruptFile) }
            var values = [Float](repeating: 0, count: count)
            values.withUnsafeMutableBytes { _ = data.copyBytes(to: $0, from: tensor.offset..<tensor.offset + count * 4) }
            return values
        }
        let size = Self.size
        embeddings = try tensor("embed", 1025, size)
        input = try Linear(weights: tensor("lstm_w_ih_0", 4 * size, size), bias: tensor("lstm_b_ih_0", 4 * size))
        recurrent = try Linear(weights: tensor("lstm_w_hh_0", 4 * size, size), bias: tensor("lstm_b_hh_0", 4 * size))
        audioLayer = try Linear(weights: tensor("joint_enc_w", size, 768), bias: tensor("joint_enc_b", size))
        textLayer = try Linear(weights: tensor("joint_pred_w", size, size), bias: tensor("joint_pred_b", size))
        output = try Linear(weights: tensor("joint_out_w", 1025, size), bias: tensor("joint_out_b", 1025))
    }

    func audio(_ frame: ArraySlice<Float>) -> [Float] {
        frame.withUnsafeBufferPointer { audioLayer($0) }
    }

    /// The text's share of the next scores, after `token`, or at the start.
    func predict(after token: Int?, state: inout State) -> [Float] {
        let size = Self.size
        let row = token.map { embeddings[($0 * size)..<(($0 + 1) * size)] } ?? ArraySlice(repeating: 0, count: size)
        let fromInput = row.withUnsafeBufferPointer { input($0) }
        let fromHidden = state.hidden.withUnsafeBufferPointer { recurrent($0) }
        func gate(_ part: Int, _ index: Int) -> Float { fromInput[part * size + index] + fromHidden[part * size + index] }
        func sigmoid(_ value: Float) -> Float { 1 / (1 + exp(-value)) }
        for index in 0..<size {
            state.cell[index] = sigmoid(gate(1, index)) * state.cell[index] + sigmoid(gate(0, index)) * tanh(gate(2, index))
            state.hidden[index] = sigmoid(gate(3, index)) * tanh(state.cell[index])
        }
        return state.hidden.withUnsafeBufferPointer { textLayer($0) }
    }

    /// Writes the score of every token to `scores`, from `position` on.
    func score(audio: [Float], prediction: [Float], to scores: inout [Float], at position: Int) {
        var joint = vDSP.add(audio, prediction)
        vDSP.threshold(joint, to: 0, with: .zeroFill, result: &joint)
        scores.withUnsafeMutableBufferPointer { scores in
            joint.withUnsafeBufferPointer { output.write($0, to: scores.baseAddress! + position) }
        }
    }
}

/// Turns audio into what the encoder takes: the logarithm of the energy in 64
/// mel bands, every 10 milliseconds.
private nonisolated final class GigaAMFeatures {
    static let bands = 64
    private static let size = 320
    private static let hop = 160
    private static let bins = size / 2 + 1

    private let transform: vDSP.DiscreteFourierTransform<Float>
    private let window: [Float]
    private let filters: [Float]

    init() throws {
        transform = try vDSP.DiscreteFourierTransform(
            count: Self.size, direction: .forward, transformType: .complexComplex, ofType: Float.self
        )
        window = (0..<Self.size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(Self.size))) }
        let highest = 2595 * log10(1 + 8000.0 / 700)
        let points = (0..<Self.bands + 2).map { 700 * (pow(10, highest * Double($0) / Double(Self.bands + 1) / 2595) - 1) }
        var filters = [Float](repeating: 0, count: Self.bins * Self.bands)
        for bin in 0..<Self.bins {
            let frequency = Double(bin) * 50
            for band in 0..<Self.bands {
                let rising = (frequency - points[band]) / (points[band + 1] - points[band])
                let falling = (points[band + 2] - frequency) / (points[band + 2] - points[band + 1])
                filters[bin * Self.bands + band] = Float(max(0, min(rising, falling)))
            }
        }
        self.filters = filters
    }

    /// Fills `output`, one row of `columns` values per band, with zeros after
    /// the end of the audio.
    /// - Returns: The number of columns that hold audio.
    func write(_ samples: ArraySlice<Float>, to output: UnsafeMutableBufferPointer<Float>, columns: Int) -> Int {
        output.update(repeating: 0)
        let audio = samples.count < Self.size
            ? Array(samples) + Array(repeating: 0, count: Self.size - samples.count) : Array(samples)
        let frames = min((audio.count - Self.size) / Self.hop + 1, columns)
        var spectrum = [Float](repeating: 0, count: frames * Self.bins)
        let zeros = [Float](repeating: 0, count: Self.size)
        var windowed = zeros, real = zeros, imaginary = zeros
        for frame in 0..<frames {
            vDSP.multiply(audio[(frame * Self.hop)..<(frame * Self.hop + Self.size)], window, result: &windowed)
            transform.transform(
                inputReal: windowed, inputImaginary: zeros, outputReal: &real, outputImaginary: &imaginary
            )
            for bin in 0..<Self.bins {
                spectrum[frame * Self.bins + bin] = real[bin] * real[bin] + imaginary[bin] * imaginary[bin]
            }
        }
        var mel = [Float](repeating: 0, count: frames * Self.bands)
        vDSP_mmul(
            spectrum, 1, filters, 1, &mel, 1, vDSP_Length(frames), vDSP_Length(Self.bands), vDSP_Length(Self.bins)
        )
        for frame in 0..<frames {
            for band in 0..<Self.bands {
                output[band * columns + frame] = log(min(1e9, max(1e-9, mel[frame * Self.bands + band])))
            }
        }
        return frames
    }
}
