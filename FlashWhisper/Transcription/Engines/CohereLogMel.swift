//
//  CohereLogMel.swift
//  FlashWhisper
//

import Accelerate
import Foundation

/// FluidAudio `CohereMelSpectrogram`과 같은 로그 멜(512 FFT, 10ms 홉, Slaney 128밴드, 밴드별 정규화)을
/// 전부 Accelerate로 계산한다. Swift 루프가 없어 최적화하지 않은 빌드에서도 속도가 같다.
///
/// A copy of CohereNanoKit's, which is internal to that package.
nonisolated final class CohereLogMel {
    struct Output {
        /// `[128, frames]` 행 우선
        let values: [Float]
        let frames: Int
        let validFrames: Int
    }

    private static let fft = 512
    private static let hop = 160
    private static let bands = 128
    private static let bins = fft / 2 + 1
    private let window: [Float]
    private let filter: [Float]
    private let setup: FFTSetup?

    init() {
        // 400 샘플 대칭 Hann 창을 512 가운데에 둔다.
        var window = [Float](repeating: 0, count: Self.fft)
        for n in 0..<400 { window[56 + n] = 0.5 * (1 - cos(2 * .pi * Float(n) / 399)) }
        self.window = window

        func mel(_ hz: Float) -> Float { hz < 1_000 ? hz * 3 / 200 : 15 + log(hz / 1_000) / 0.06875177742 }
        func hz(_ mel: Float) -> Float { mel < 15 ? mel * 200 / 3 : 1_000 * exp(0.06875177742 * (mel - 15)) }
        let step = (mel(8_000) - mel(0)) / Float(Self.bands + 1)
        let points = (0..<(Self.bands + 2)).map { hz(mel(0) + Float($0) * step) }
        var filter = [Float](repeating: 0, count: Self.bands * Self.bins)
        for band in 0..<Self.bands {
            let (lower, center, upper) = (points[band], points[band + 1], points[band + 2])
            let norm = 2 / max(upper - lower, 1e-10)
            for bin in 0..<Self.bins {
                let frequency = 16_000 * Float(bin) / Float(Self.fft)
                guard frequency >= lower, frequency <= upper else { continue }
                let weight = frequency <= center
                    ? (frequency - lower) / max(center - lower, 1e-10) : (upper - frequency) / max(upper - center, 1e-10)
                filter[band * Self.bins + bin] = weight * norm
            }
        }
        self.filter = filter
        setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2))  // 512 = 2^9
    }

    deinit {
        if let setup { vDSP_destroy_fftsetup(setup) }
    }

    func compute(_ audio: [Float]) -> Output {
        let count = audio.count
        let validFrames = count / Self.hop
        let pad = Self.fft / 2
        let frames = 1 + count / Self.hop
        let half = Self.fft / 2
        var padded = [Float](repeating: 0, count: count + 2 * pad)
        var power = [Float](repeating: 0, count: Self.bins * frames)
        var values = [Float](repeating: 0, count: Self.bands * frames)
        // 설정을 못 만들면 유효 프레임 0으로 돌려줘 호출한 쪽이 오류를 낸다.
        guard count > 1, let setup else { return Output(values: values, frames: frames, validFrames: 0) }

        audio.withUnsafeBufferPointer { source in
            padded.withUnsafeMutableBufferPointer { target in
                guard let from = source.baseAddress, let to = target.baseAddress else { return }
                // 프리엠퍼시스: y[i] = x[i] - 0.97 x[i-1]
                to[pad] = from[0]
                var factor: Float = -0.97
                vDSP_vsma(from, 1, &factor, from + 1, 1, to + pad + 1, 1, vDSP_Length(count - 1))
            }
        }

        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var windowed = [Float](repeating: 0, count: Self.fft)
        padded.withUnsafeBufferPointer { source in
            power.withUnsafeMutableBufferPointer { target in
                real.withUnsafeMutableBufferPointer { realPointer in
                    imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                        windowed.withUnsafeMutableBufferPointer { frame in
                            guard let from = source.baseAddress, let to = target.baseAddress,
                                  let realp = realPointer.baseAddress, let imagp = imaginaryPointer.baseAddress,
                                  let samples = frame.baseAddress else { return }
                            var split = DSPSplitComplex(realp: realp, imagp: imagp)
                            for index in 0..<frames {
                                vDSP_vmul(from + index * Self.hop, 1, window, 1, samples, 1, vDSP_Length(Self.fft))
                                samples.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                    vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                                }
                                vDSP_fft_zrip(setup, &split, 1, 9, FFTDirection(kFFTDirection_Forward))
                                // 묶인 형식: real[0] = DC, imag[0] = 나이퀴스트
                                let (direct, nyquist) = (realp[0], imagp[0])
                                vDSP_zvmags(&split, 1, to + index, frames, vDSP_Length(half))
                                to[index] = direct * direct
                                to[half * frames + index] = nyquist * nyquist
                            }
                        }
                    }
                }
            }
        }
        // vDSP는 2배 크기로 돌려준다: (x/2)^2 = x^2/4
        var quarter: Float = 0.25
        vDSP_vsmul(power, 1, &quarter, &power, 1, vDSP_Length(power.count))
        vDSP_mmul(
            filter, 1, power, 1, &values, 1, vDSP_Length(Self.bands), vDSP_Length(frames), vDSP_Length(Self.bins)
        )

        values.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var floor: Float = 5.960_464_5e-08
            var total = Int32(buffer.count)
            vDSP_vsadd(base, 1, &floor, base, 1, vDSP_Length(buffer.count))
            vvlogf(base, base, &total)
            // 밴드마다 유효 프레임의 평균 0, 표준편차(n-1) 1로. 뒤쪽 프레임은 0.
            for band in 0..<Self.bands {
                let row = base + band * frames
                if validFrames > 1 {
                    var mean: Float = 0
                    vDSP_meanv(row, 1, &mean, vDSP_Length(validFrames))
                    var shift = -mean
                    vDSP_vsadd(row, 1, &shift, row, 1, vDSP_Length(validFrames))
                    var squares: Float = 0
                    vDSP_svesq(row, 1, &squares, vDSP_Length(validFrames))
                    let deviation = sqrt(squares / Float(validFrames - 1))
                    var scale = (deviation.isFinite ? deviation : 0) + 1e-5
                    vDSP_vsdiv(row, 1, &scale, row, 1, vDSP_Length(validFrames))
                }
                if validFrames < frames { vDSP_vclr(row + validFrames, 1, vDSP_Length(frames - validFrames)) }
            }
        }
        return Output(values: values, frames: frames, validFrames: validFrames)
    }
}
