//
//  CohereLargeRuntime.swift
//  FlashWhisper
//

import Accelerate
import CohereNanoKit
import CoreML
import FluidAudio
import Foundation

/// Cohere Transcribe 2.0 (the large model) on Core ML, decoding up to four
/// windows of at most 35 seconds at once.
///
/// CohereNanoKit's runtime with the large model's parts. The encoder, the
/// word timestamp head and the vocabulary are FluidInference's conversion as
/// downloaded (`cohere_encoder_v3`, which already applies the bridge to the
/// decoder's width). The decoder is converted from the original checkpoint
/// the way CohereNanoKit's is: its attention caches live in an `MLState`,
/// one `prefill` call per group handles the encoder output and the prompt,
/// and each `step` call decodes one token for all four windows.
actor CohereLargeRuntime {
    /// 단일 창은 1.0 디코더와 호환된다. 4구간 처리에는 1.0.1의 다중 함수 디코더가 필요하다.
    nonisolated enum Decoding: Int, Sendable {
        case single = 1
        case batch4 = 4
    }

    nonisolated let batchSize: Int
    nonisolated let compute: CohereComputeTarget
    /// The folder with FluidInference's files (`sourceFiles`).
    nonisolated let modelDirectory: URL
    /// The folder with the converted decoder (`decoderFiles`).
    nonisolated let decoderDirectory: URL
    private var models: Models?

    /// FluidInference's files, used as downloaded.
    static let sourceFiles = [
        "cohere_encoder_v3.mlmodelc", "cohere_alignment_head.mlmodelc", "vocab.json", "alignment_tokenizer.json",
    ]
    /// The decoder converted from the original checkpoint, and its input embeddings.
    static let decoderFiles = ["Decoder.mlmodelc", "embed_tokens.bin"]

    static let hidden = 1024
    /// Width of the encoder output the decoder reads (after the bridge).
    static let encoderHidden = 1024
    static let headDim = 128
    static let vocabSize = 16_384
    /// 정렬 헤드와 prefill의 고정 입력 크기 (35초)
    static let encoderFrames = 438
    static let prompt = 6
    /// self K/V 상태 슬롯 수 = 프롬프트 6 + 출력 토큰 상한 250
    static let slots = 256
    static let prefillSlots = 32
    static let masked: Float16 = -10_000
    /// Mel frames of the encoder's fixed input (35 seconds).
    static let melFrames = 3_500

    init(modelDirectory: URL, decoderDirectory: URL, compute: CohereComputeTarget, decoding: Decoding) {
        batchSize = decoding.rawValue
        self.modelDirectory = modelDirectory
        self.decoderDirectory = decoderDirectory
        self.compute = compute
    }

    private let mel = CohereLogMel()

    nonisolated func missingModelFiles() -> [String] {
        let fm = FileManager.default
        return Self.sourceFiles.filter { !fm.fileExists(atPath: modelDirectory.appendingPathComponent($0).path) }
            + Self.decoderFiles.filter { !fm.fileExists(atPath: decoderDirectory.appendingPathComponent($0).path) }
    }

    var isLoaded: Bool { models != nil }

    /// 피크가 -60dBFS 미만인 무음 구간인지 (인코더에 보낼 필요 없음)
    nonisolated static func isSilent(_ samples: ArraySlice<Float>) -> Bool {
        CoherePipeline.isEffectivelySilent(samples)
    }

    // MARK: - Models

    /// 디코더 함수 하나와 그 입력 배열. 배열은 한 번 만들고 스텝마다 값만 바꾼다.
    private nonisolated final class Function {
        let model: MLModel
        let provider: MLDictionaryFeatureProvider
        let arrays: [String: MLMultiArray]

        init(
            model: MLModel, tokens: Int, slots: Int, batch: Int, extra: [String: [Int]] = [:]
        ) throws {
            self.model = model
            var shapes: [String: [Int]] = [
                "x": [1, CohereLargeRuntime.hidden, 1, tokens * batch],
                "cos": [1, 1, tokens, CohereLargeRuntime.headDim],
                "sin": [1, 1, tokens, CohereLargeRuntime.headDim],
                "keep": [1, 1, slots, 1],
                "write": [1, 1, slots, tokens],
                "self_mask": [1, 1, tokens, slots],
                "cross_mask": [1, batch == 1 ? 1 : 8 * batch, 1, CohereLargeRuntime.encoderFrames],
            ]
            shapes.merge(extra) { _, new in new }
            var arrays: [String: MLMultiArray] = [:]
            for (name, shape) in shapes {
                let array = try MLMultiArray(shape: shape.map(NSNumber.init(value:)), dataType: .float16)
                array.withUnsafeMutableBufferPointer(ofType: Float16.self) { pointer, _ in
                    pointer.initialize(repeating: 0)
                }
                arrays[name] = array
            }
            self.arrays = arrays
            provider = try MLDictionaryFeatureProvider(dictionary: arrays)
        }

        func edit(_ name: String, _ body: (UnsafeMutableBufferPointer<Float16>) -> Void) {
            arrays[name]?.withUnsafeMutableBufferPointer(ofType: Float16.self) { pointer, _ in body(pointer) }
        }
    }

    private nonisolated struct Models {
        let encoder: MLModel
        let head: MLModel
        let headClasses: Int
        let tokenizer: CohereAlignmentTokenizer
        let pieces: [String]
        let pieceTable: CohereVocabularyBooster.PieceTable
        let embeddings: Data
        let prefill: Function
        let step: Function
        /// One-window functions: a lone window decodes about twice as fast
        /// through them as through one lane of the four-window functions.
        let singlePrefill: Function?
        let singleStep: Function?
        let cosines: [Float16]
        let sines: [Float16]
    }

    func prepare() async throws {
        guard models == nil else { return }
        let missing = missingModelFiles()
        guard missing.isEmpty else { throw CohereRuntimeError.modelFilesMissing(missing) }
        let units: MLComputeUnits = compute == .cpuOnly ? .cpuOnly : .cpuAndNeuralEngine

        func load(_ url: URL, function: String? = nil) async throws -> MLModel {
            try await Self.load(url, function: function, units: units)
        }

        let vocabulary = try JSONDecoder().decode(
            [String: String].self, from: Data(contentsOf: modelDirectory.appendingPathComponent("vocab.json"))
        )
        var pieces = [String](repeating: "", count: Self.vocabSize)
        for (key, piece) in vocabulary {
            if let id = Int(key), pieces.indices.contains(id) { pieces[id] = piece }
        }
        let embeddings = try Data(
            contentsOf: decoderDirectory.appendingPathComponent("embed_tokens.bin"), options: .mappedIfSafe
        )
        guard embeddings.count == Self.vocabSize * Self.hidden * 2 else {
            throw CohereAsrError.invalidInput("embedding size")
        }

        let head = try await load(modelDirectory.appendingPathComponent("cohere_alignment_head.mlmodelc"))
        guard let classes = head.modelDescription.outputDescriptionsByName["word_timestamp_logits"]?
            .multiArrayConstraint?.shape.last?.intValue else {
            throw CohereAsrError.modelNotFound("alignment head output")
        }

        let encoder = try await load(modelDirectory.appendingPathComponent("cohere_encoder_v3.mlmodelc"))

        let decoderURL = decoderDirectory.appendingPathComponent("Decoder.mlmodelc")
        func functions(batch: Int) async throws -> (prefill: Function, step: Function) {
            let suffix = batch == 1 ? "" : "_batch4"
            let step = try Function(
                model: try await load(decoderURL, function: "step_\(Self.slots)_\(Self.encoderFrames)" + suffix),
                tokens: 1, slots: Self.slots, batch: batch
            )
            let prefill = try Function(
                model: try await load(decoderURL, function: "prefill" + suffix),
                tokens: Self.prompt, slots: Self.prefillSlots, batch: batch,
                extra: ["enc": [1, Self.encoderFrames * batch, Self.encoderHidden]]
            )
            return (prefill, step)
        }
        let (prefill, step) = try await functions(batch: batchSize)
        let single = batchSize > 1 ? try await functions(batch: 1) : nil

        // RoPE rotate_half: 같은 64개 주파수를 앞·뒤 절반에 각각 적용한다.
        var cosines = [Float16](repeating: 0, count: Self.slots * Self.headDim)
        var sines = cosines
        for position in 0..<Self.slots {
            for j in 0..<64 {
                let angle = Double(position) * pow(10_000, -Double(j) / 64)
                let offset = position * Self.headDim + j
                cosines[offset] = Float16(cos(angle))
                sines[offset] = Float16(sin(angle))
                cosines[offset + 64] = cosines[offset]
                sines[offset + 64] = sines[offset]
            }
        }

        // 프롬프트 6토큰의 위치·마스크는 창과 무관하다.
        for prefill in [prefill, single?.prefill].compactMap({ $0 }) {
            prefill.edit("cos") { _ = $0.update(fromContentsOf: cosines[0..<(Self.prompt * Self.headDim)]) }
            prefill.edit("sin") { _ = $0.update(fromContentsOf: sines[0..<(Self.prompt * Self.headDim)]) }
            prefill.edit("keep") { keep in
                for slot in 0..<Self.prefillSlots { keep[slot] = slot < Self.prompt ? 0 : 1 }
            }
            prefill.edit("write") { write in
                for token in 0..<Self.prompt { write[token * Self.prompt + token] = 1 }
            }
            prefill.edit("self_mask") { mask in
                for token in 0..<Self.prompt {
                    for slot in 0..<Self.prefillSlots where slot > token {
                        mask[token * Self.prefillSlots + slot] = Self.masked
                    }
                }
            }
        }

        models = Models(
            encoder: encoder, head: head, headClasses: classes,
            tokenizer: try CohereAlignmentTokenizer.load(
                from: modelDirectory.appendingPathComponent("alignment_tokenizer.json")
            ),
            pieces: pieces, pieceTable: CohereVocabularyBooster.PieceTable(pieces: pieces), embeddings: embeddings, prefill: prefill, step: step,
            singlePrefill: single?.prefill, singleStep: single?.step, cosines: cosines, sines: sines
        )
    }

    func unload() {
        models = nil
    }

    private static func load(_ url: URL, function: String?, units: MLComputeUnits) async throws -> MLModel {
        try Task.checkCancellation()
        let config = MLModelConfiguration()
        config.computeUnits = units
        if let function { config.functionName = function }
        return try await MLModel.load(contentsOf: url, configuration: config)
    }

    // MARK: - Transcribe

    func transcribeWindow(
        _ samples: [Float], language: String?, mode: CohereTranscriptMode
    ) async throws -> CohereWindowResult {
        let results = try await transcribeWindows([samples], language: language, mode: mode)
        guard let first = results.first else { throw CohereAsrError.decodingFailed("empty result") }
        return first
    }

    /// 추론에 넘긴 정렬 입력은 이후 변경하지 않는다. 묶음 안에서는 한 창씩 예측한다.
    private nonisolated struct HeadInput: @unchecked Sendable {
        let model: MLModel
        let provider: MLDictionaryFeatureProvider
        let length: Int
        let classes: Int

        func predict() -> Task<(ctc: [Float], boundary: [Float]), Error> {
            Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try autoreleasepool {
                    try CohereLargeRuntime.headLogits(
                        model.prediction(from: provider), featureLength: length, classes: classes
                    )
                }
            }
        }
    }

    /// 같은 언어와 스타일의 16kHz 모노 창을 입력 순서대로 전사한다.
    /// 같은 언어와 모드의 창 1~batchSize개를 전사하고 입력 순서대로 돌려준다.
    /// encoderSeconds와 decoderSeconds는 묶음 전체 시간을 입력 창 수로 나눈 값이다.
    /// - Parameter vocabulary: 우선해서 적을 단어들. `CohereVocabularyBooster` 참고.
    func transcribeWindows(
        _ group: [[Float]], language: String?, mode: CohereTranscriptMode, vocabulary: [String] = []
    ) async throws -> [CohereWindowResult] {
        guard (1...batchSize).contains(group.count) else { throw CohereAsrError.invalidInput("batch size") }
        guard let models else { throw CohereRuntimeError.notLoaded }
        let model = CohereAsrConfig.Model.transcribe2
        let languageCase = language.flatMap(CohereAsrConfig.Language.init(rawValue:))
        let started = ProcessInfo.processInfo.systemUptime
        var valids = [Int]()
        var heads: [HeadInput] = []
        var prefill = models.prefill, step = models.step, batch = batchSize
        if group.count == 1, let singlePrefill = models.singlePrefill, let singleStep = models.singleStep {
            (prefill, step, batch) = (singlePrefill, singleStep, 1)
        }
        var allFeatures: [CohereLogMel.Output] = []
        for samples in group {
            let features = mel.compute(samples)
            guard features.validFrames > 0 else {
                throw CohereAsrError.invalidInput("Audio too short to extract mel features")
            }
            allFeatures.append(features)
        }
        // The encoder runs on the CPU, where windows encoded side by side
        // finish about 1.5x sooner than one after another, with the same output.
        let encoder = models.encoder
        let encoded = try await withThrowingTaskGroup(of: (Int, Encoded).self) { tasks in
            for (index, features) in allFeatures.enumerated() {
                tasks.addTask(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return (index, try autoreleasepool { try Self.run(features, encoder: encoder) })
                }
            }
            var all = [Encoded?](repeating: nil, count: allFeatures.count)
            for try await (index, value) in tasks { all[index] = value }
            return all.compactMap { $0 }
        }
        for (index, features) in allFeatures.enumerated() {
            try Task.checkCancellation()
            let headInput = try Self.place(encoded[index], into: prefill, lane: index)
            valids.append(model.encoderValidFrames(
                featureLength: min(features.validFrames, Self.melFrames), encoderSeqLen: Self.encoderFrames
            ))
            heads.append(HeadInput(
                model: models.head, provider: headInput,
                length: min(features.validFrames, Self.melFrames), classes: models.headClasses
            ))
        }
        let encodedAt = ProcessInfo.processInfo.systemUptime
        let promptTokens = try model.promptSequence(language: languageCase, mode: mode == .clean ? .clean : .verbatim)
        // CTC 출력은 구간당 약 25 MiB다. 디코딩 중 첫 구간만 계산하고,
        // CPU가 현재 구간을 정렬하는 동안 다음 한 구간만 미리 계산한다.
        var pending = heads[0].predict()
        defer { pending.cancel() }
        var decoded: (tokens: [[Int]], capped: [Bool])
        if let booster = CohereVocabularyBooster(words: vocabulary, table: models.pieceTable) {
            let boosted = try decode(models, prefill: prefill, step: step, batch: batch, valid: valids, prompt: promptTokens, booster: booster)
            decoded = (boosted.tokens, boosted.capped)
            // 단어장 때문에 바뀐 토큰이 있을 때만 단어장 없이 다시 디코딩해 비교한다.
            if boosted.changed.contains(true) {
                let plain = try decode(models, prefill: prefill, step: step, batch: batch, valid: valids, prompt: promptTokens)
                for index in group.indices where boosted.changed[index] {
                    decoded.tokens[index] = booster.merge(plain: plain.tokens[index], boosted: boosted.tokens[index])
                    decoded.capped[index] = plain.capped[index]
                }
            }
        } else {
            let plain = try decode(models, prefill: prefill, step: step, batch: batch, valid: valids, prompt: promptTokens)
            decoded = (plain.tokens, plain.capped)
        }
        let decodedAt = ProcessInfo.processInfo.systemUptime
        var results = [CohereWindowResult]()
        for index in group.indices {
            try Task.checkCancellation()
            let alignStart = ProcessInfo.processInfo.systemUptime
            let prediction = await pending.result
            if index + 1 < heads.count { pending = heads[index + 1].predict() }
            let ids = decoded.tokens[index]
            let text = Self.text(ids[...], pieces: models.pieces)
            var words: [CohereWord] = []
            var alignmentError: String?
            var hasTimings = false
            do {
                let aligned = Self.align(
                    try prediction.get(), tokens: ids, text: text, featureLength: heads[index].length,
                    models: models, language: languageCase
                )
                hasTimings = true
                alignmentError = aligned.alignmentError
                words = zip(aligned.wordTimings, aligned.tokenTimings).map { word, token in
                    CohereWord(text: word.word, start: word.startTime, end: word.endTime,
                               confidence: token.confidence > 0 ? token.confidence : nil)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                alignmentError = error.localizedDescription
            }
            results.append(CohereWindowResult(
                text: text, words: words, hasWordTimings: hasTimings, isCapped: decoded.capped[index],
                encoderSeconds: (encodedAt - started) / Double(group.count),
                decoderSeconds: (decodedAt - encodedAt) / Double(group.count),
                alignmentSeconds: ProcessInfo.processInfo.systemUptime - alignStart, alignmentError: alignmentError
            ))
        }
        return results
    }

    /// Runs the encoder on one window. Its output for the decoder goes
    /// straight into lane `lane` of prefill's `enc` input; the two block
    /// states the word timestamp head reads are returned as its input.
    private nonisolated struct Encoded: @unchecked Sendable {
        let output: MLFeatureProvider
        let mel: MLMultiArray
        let length: MLMultiArray
    }

    /// Runs the encoder on one window. Safe to call for several windows at once.
    private nonisolated static func run(_ features: CohereLogMel.Output, encoder: MLModel) throws -> Encoded {
        let frames = melFrames
        let mel = try MLMultiArray(shape: [1, 128, NSNumber(value: frames)], dataType: .float32)
        mel.withUnsafeMutableBufferPointer(ofType: Float.self) { destination, _ in
            memset(destination.baseAddress, 0, destination.count * MemoryLayout<Float>.stride)
            features.values.withUnsafeBufferPointer { source in
                guard let from = source.baseAddress, let to = destination.baseAddress else { return }
                let count = min(features.frames, frames) * MemoryLayout<Float>.stride
                for bin in 0..<128 { memcpy(to + bin * frames, from + bin * features.frames, count) }
            }
        }
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = NSNumber(value: min(features.validFrames, frames))
        let output = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "input_features": mel, "feature_length": length,
        ]))
        return Encoded(output: output, mel: mel, length: length)
    }

    /// Copies one window's encoder output into lane `lane` of prefill's `enc`
    /// input and returns the input of the word timestamp head.
    private static func place(
        _ encoded: Encoded, into prefill: Function, lane: Int
    ) throws -> MLDictionaryFeatureProvider {
        let output = encoded.output, mel = encoded.mel, length = encoded.length
        let width = encoderHidden
        guard let hidden = output.featureValue(for: "hidden_states")?.multiArrayValue, hidden.dataType == .float16,
              hidden.shape.map(\.intValue) == [1, encoderFrames, width],
              let timestamp = output.featureValue(for: "word_timestamp_states")?.multiArrayValue,
              let boundary = output.featureValue(for: "word_boundary_states")?.multiArrayValue else {
            throw CohereAsrError.encodingFailed("encoder output")
        }
        let strides = hidden.strides.map(\.intValue)
        guard strides[2] == 1 else { throw CohereAsrError.encodingFailed("encoder strides") }
        hidden.withUnsafeBufferPointer(ofType: Float16.self) { source in
            prefill.edit("enc") { all in
                guard let from = source.baseAddress, let to = all.baseAddress else { return }
                let start = to + lane * encoderFrames * width
                for row in 0..<encoderFrames {
                    memcpy(start + row * width, from + row * strides[1], width * MemoryLayout<Float16>.stride)
                }
            }
        }
        return try MLDictionaryFeatureProvider(dictionary: [
            "word_timestamp_states": timestamp, "word_boundary_states": boundary,
            "input_features": mel, "feature_length": length,
        ])
    }

    private func decode(
        _ models: Models, prefill: Function, step: Function, batch: Int, valid: [Int], prompt: [Int],
        booster: CohereVocabularyBooster? = nil
    ) throws -> (tokens: [[Int]], capped: [Bool], changed: [Bool]) {
        let hidden = Self.hidden
        let embeddings = models.embeddings
        let maskHeads = batch == 1 ? 1 : 8
        // 마지막 묶음의 비어 있는 행은 한 프레임만 열어 두고 결과를 무시한다.
        func mask(_ values: UnsafeMutableBufferPointer<Float16>) {
            for lane in 0..<batch {
                let count = lane < valid.count ? valid[lane] : 1
                for head in 0..<maskHeads {
                    let start = (lane * maskHeads + head) * Self.encoderFrames
                    for frame in 0..<Self.encoderFrames {
                        values[start + frame] = frame < count ? 0 : Self.masked
                    }
                }
            }
        }
        prefill.edit("x") { x in
            embeddings.withUnsafeBytes { bytes in
                let table = bytes.bindMemory(to: Float16.self)
                for (index, id) in prompt.enumerated() {
                    for channel in 0..<hidden {
                        for lane in 0..<batch { x[(channel * batch + lane) * Self.prompt + index] = table[id * hidden + channel] }
                    }
                }
            }
        }
        prefill.edit("cross_mask", mask)
        let state = prefill.model.makeState()
        var boosting = Array(repeating: CohereVocabularyBooster.State(), count: valid.count)
        var ids = try autoreleasepool {
            try Self.argmax(prefill.model.prediction(from: prefill.provider, using: state), batch: batch, booster: booster, boosting: &boosting)
        }
        step.edit("keep") { $0.update(repeating: 1) }
        step.edit("write") { $0.update(repeating: 0) }
        step.edit("self_mask") { values in
            for slot in 0..<Self.slots { values[slot] = slot < Self.prompt ? 0 : Self.masked }
        }
        step.edit("cross_mask", mask)
        var tokens = Array(repeating: [Int](), count: valid.count)
        var done = Array(repeating: false, count: valid.count)
        let eos = CohereAsrConfig.SpecialTokens.eosToken
        for at in Self.prompt...Self.slots {
            for lane in valid.indices where !done[lane] {
                if ids[lane] == eos { done[lane] = true }
                else { tokens[lane].append(ids[lane]) }
            }
            if done.allSatisfy({ $0 }) || at == Self.slots { break }
            try Task.checkCancellation()
            step.edit("x") { x in
                embeddings.withUnsafeBytes { bytes in
                    let table = bytes.bindMemory(to: Float16.self)
                    if batch == 1 {
                        let start = ids[0] * hidden
                        _ = x.update(fromContentsOf: table[start..<(start + hidden)])
                        return
                    }
                    // 채널별로 네 임베딩을 교차 배치한다. Float16 비트는 변환하지 않는다.
                    let rowBytes = hidden * MemoryLayout<Float16>.size
                    func plane(_ id: Int) -> vImage_Buffer {
                        vImage_Buffer(data: UnsafeMutableRawPointer(mutating: table.baseAddress! + id * hidden),
                                      height: 1, width: vImagePixelCount(hidden), rowBytes: rowBytes)
                    }
                    var a = plane(ids[0]), b = plane(ids[1]), c = plane(ids[2]), d = plane(ids[3])
                    var dest = vImage_Buffer(data: x.baseAddress!, height: 1, width: vImagePixelCount(hidden), rowBytes: rowBytes * 4)
                    vImageConvert_Planar16UtoARGB16U(&a, &b, &c, &d, &dest, 0)
                }
            }
            let rope = (at * Self.headDim)..<((at + 1) * Self.headDim)
            step.edit("cos") { _ = $0.update(fromContentsOf: models.cosines[rope]) }
            step.edit("sin") { _ = $0.update(fromContentsOf: models.sines[rope]) }
            step.edit("keep") { $0[at] = 0 }
            step.edit("write") { $0[at] = 1 }
            step.edit("self_mask") { $0[at] = 0 }
            ids = try autoreleasepool {
                try Self.argmax(step.model.prediction(from: step.provider, using: state), batch: batch, booster: booster, boosting: &boosting)
            }
            step.edit("keep") { $0[at] = 1 }
            step.edit("write") { $0[at] = 0 }
        }
        return (tokens, done.map { !$0 }, boosting.map(\.changedToken))
    }

    private static func argmax(
        _ output: MLFeatureProvider, batch: Int, booster: CohereVocabularyBooster?,
        boosting: inout [CohereVocabularyBooster.State]
    ) throws -> [Int] {
        // 1.0 모델은 [1, vocabSize, 1], 1.0.1 모델은 [batch, vocabSize]를 출력한다.
        guard let logits = output.featureValue(for: "logits")?.multiArrayValue,
              logits.dataType == .float16, logits.count == batch * vocabSize,
              logits.shape.count >= 2, logits.shape[0].intValue == batch,
              logits.shape[1].intValue == vocabSize, logits.strides[1].intValue == 1 else {
            throw CohereAsrError.decodingFailed("logits")
        }
        let stride = logits.strides[0].intValue
        return try logits.withUnsafeBufferPointer(ofType: Float16.self) { values in
            try withUnsafeTemporaryAllocation(of: Float.self, capacity: vocabSize) { scratch in
                guard let from = values.baseAddress, let to = scratch.baseAddress else {
                    throw CohereAsrError.decodingFailed("logits")
                }
                return try (0..<batch).map { lane in
                    convert(from + lane * stride, rowStride: vocabSize, to: to, rows: 1, columns: vocabSize)
                    var bestValue: Float = 0
                    var best: vDSP_Length = 0
                    vDSP_maxvi(to, 1, &bestValue, &best, vDSP_Length(vocabSize))
                    guard bestValue.isFinite else { throw CohereAsrError.decodingFailed("non-finite logits") }
                    // 비어 있는 행에는 단어장을 적용하지 않는다.
                    guard let booster, boosting.indices.contains(lane) else { return Int(best) }
                    return booster.choose(to, best: Int(best), state: &boosting[lane])
                }
            }
        }
    }

    /// Float16 → Float
    private static func convert(
        _ source: UnsafePointer<Float16>, rowStride: Int, to destination: UnsafeMutablePointer<Float>,
        rows: Int, columns: Int
    ) {
        var from = vImage_Buffer(
            data: UnsafeMutableRawPointer(mutating: source), height: vImagePixelCount(rows),
            width: vImagePixelCount(columns), rowBytes: rowStride * MemoryLayout<Float16>.stride
        )
        var to = vImage_Buffer(
            data: destination, height: vImagePixelCount(rows), width: vImagePixelCount(columns),
            rowBytes: columns * MemoryLayout<Float>.stride
        )
        vImageConvert_Planar16FtoPlanarF(&from, &to, 0)
    }

    // MARK: - Text

    private static func byte(_ piece: String) -> UInt8? {
        guard piece.utf8.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">") else { return nil }
        return UInt8(piece.dropFirst(3).dropLast(), radix: 16)
    }

    private static func isSpecial(_ id: Int, pieces: [String]) -> Bool {
        id <= 4 || pieces[id].isEmpty || pieces[id].hasPrefix("<|")
    }

    /// SentencePiece의 <0x00>…<0xFF> 토큰은 UTF-8 바이트들을 모은 뒤 한 번에 변환한다.
    static func text(_ ids: ArraySlice<Int>, pieces: [String]) -> String {
        var bytes: [UInt8] = []
        for id in ids where !isSpecial(id, pieces: pieces) {
            if let value = byte(pieces[id]) {
                bytes.append(value)
            } else {
                bytes.append(contentsOf: pieces[id].utf8)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "\u{2581}", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 정렬 단위: ja/zh는 토큰 조각마다, 그 밖은 ▁로 시작하는 단어마다 (FluidAudio `alignmentUnits`와 같음)
    static func units(_ ids: [Int], pieces: [String], noSpace: Bool) -> [String] {
        var units: [String] = []
        var start: Int?
        func flush(_ end: Int) {
            if let begin = start, begin < end { units.append(text(ids[begin..<end], pieces: pieces)) }
            start = nil
        }
        for (index, id) in ids.enumerated() {
            if isSpecial(id, pieces: pieces) {
                flush(index)
            } else if noSpace {
                units.append(byte(pieces[id]) != nil ? "\u{FFFD}" : text(ids[index...index], pieces: pieces))
            } else {
                if pieces[id].hasPrefix("\u{2581}") { flush(index) }
                if start == nil { start = index }
            }
        }
        flush(ids.count)
        return units
    }

    /// 언어를 감지한 경우: 글자의 과반이 한자·가나면 토큰 단위로 정렬한다.
    static func looksSpaceless(_ text: String) -> Bool {
        var letters = 0
        var cjk = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            letters += 1
            switch scalar.value {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F: cjk += 1
            default: break
            }
        }
        return letters > 0 && 2 * cjk > letters
    }

    // MARK: - Alignment

    /// 정렬 헤드 출력에서 유효 구간만 복사한다 (CTC 80ms 프레임, 경계 10ms 프레임).
    private static func headLogits(
        _ output: MLFeatureProvider, featureLength: Int, classes: Int
    ) throws -> (ctc: [Float], boundary: [Float]) {
        let frames = (featureLength + CohereWordAligner.Config().subsamplingFactor - 1)
            / CohereWordAligner.Config().subsamplingFactor
        guard let ctc = output.featureValue(for: "word_timestamp_logits")?.multiArrayValue,
              let boundary = output.featureValue(for: "word_boundary_logits")?.multiArrayValue,
              ctc.shape.count == 3, boundary.shape.count == 3, frames <= ctc.shape[1].intValue,
              featureLength <= boundary.shape[1].intValue,
              ctc.shape[2].intValue == classes, boundary.shape[2].intValue == 2 else {
            throw CohereAsrError.encodingFailed("alignment head outputs")
        }
        return (try rows(ctc, count: frames, columns: classes), try rows(boundary, count: featureLength, columns: 2))
    }

    private static func align(
        _ logits: (ctc: [Float], boundary: [Float]), tokens: [Int], text: String, featureLength: Int,
        models: Models, language: CohereAsrConfig.Language?
    ) -> CohereWordAligner.AlignmentResult {
        let noSpace = language?.writesWithoutSpaces ?? looksSpaceless(text)
        return CohereWordAligner.alignWindow(
            text: text,
            units: units(tokens, pieces: models.pieces, noSpace: noSpace),
            wordTimestampLogits: logits.ctc,
            vocabSize: models.headClasses,
            validMelFrames: featureLength,
            wordBoundaryLogits: logits.boundary,
            tokenizer: models.tokenizer,
            language: language
        )
    }

    /// `[1, rows', columns]` 출력의 앞 `count`행을 Float 배열로 (행 패딩이 있어도 strides대로 읽는다)
    private static func rows(_ array: MLMultiArray, count: Int, columns: Int) throws -> [Float] {
        var result = [Float](repeating: 0, count: count * columns)
        let strides = array.strides.map(\.intValue)
        guard strides.count == 3, strides[2] == 1 else { throw CohereAsrError.encodingFailed("head strides") }
        try result.withUnsafeMutableBufferPointer { target in
            guard let to = target.baseAddress else { return }
            switch array.dataType {
            case .float32:
                array.withUnsafeBufferPointer(ofType: Float.self) { source in
                    guard let from = source.baseAddress else { return }
                    for row in 0..<count {
                        memcpy(to + row * columns, from + row * strides[1], columns * MemoryLayout<Float>.stride)
                    }
                }
            case .float16:
                array.withUnsafeBufferPointer(ofType: Float16.self) { source in
                    guard let from = source.baseAddress else { return }
                    Self.convert(from, rowStride: strides[1], to: to, rows: count, columns: columns)
                }
            default:
                throw CohereAsrError.encodingFailed("head data type")
            }
        }
        return result
    }
}
