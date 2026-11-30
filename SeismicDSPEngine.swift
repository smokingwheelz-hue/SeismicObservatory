import Foundation
import SwiftUI
import UIKit

struct ProcessedSample: Identifiable {
    let id: Int
    let ts: Double
    let geo45: Double
    let ax: Double
    let ay: Double
    let az: Double
    let ext05: Double
    let netPga: Double
    let mmi: Double
}

struct LiveDSPTelemetry {
    var staLtaRatio: Double = 1.0
    var lfHfRatio: Double = 1.0
    var teleStaLtaRatio: Double = 1.0
    var localQuakeActive: Bool = false
    var teleseismicActive: Bool = false
}

final class BiquadFilter {
    private let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2
        self.a1 = a1; self.a2 = a2
    }

    static func butterworth(highpass: Bool, freq: Double, fs: Double = 30.0, q: Double = 0.7071) -> BiquadFilter {
        let w0 = 2.0 * .pi * freq / fs
        let alpha = sin(w0) / (2.0 * q)
        let cosW0 = cos(w0)
        let b0: Double, b1: Double, b2: Double
        if highpass {
            b0 = (1.0 + cosW0) / 2.0
            b1 = -(1.0 + cosW0)
            b2 = (1.0 + cosW0) / 2.0
        } else {
            b0 = (1.0 - cosW0) / 2.0
            b1 = 1.0 - cosW0
            b2 = (1.0 - cosW0) / 2.0
        }
        let a0 = 1.0 + alpha
        return BiquadFilter(
            b0: b0 / a0, b1: b1 / a0, b2: b2 / a0,
            a1: (-2.0 * cosW0) / a0, a2: (1.0 - alpha) / a0
        )
    }

    func reset() {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
    }

    func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x
        y2 = y1; y1 = y.isNaN ? 0.0 : y
        return y1
    }
}

final class WielandtPeriodExtender {
    private var prevX = 0.0
    private var hpY = 0.0
    private var lp1 = 0.0
    private var lp2 = 0.0

    func reset() {
        prevX = 0; hpY = 0; lp1 = 0; lp2 = 0
    }

    func process(_ x: Double) -> Double {
        hpY = 0.965 * (hpY + x - prevX)
        prevX = x
        lp1 += 0.115 * (hpY - lp1)
        lp2 += 0.115 * (lp1 - lp2)
        return lp2 * 2.2
    }
}

final class DCRemover {
    private var mean = 0.0
    private var initialized = false

    func reset() {
        mean = 0; initialized = false
    }

    func process(_ x: Double) -> Double {
        if !initialized {
            mean = x
            initialized = true
        } else {
            mean += 0.005 * (x - mean)
        }
        return x - mean
    }
}

final class OnDeviceDSPEngine {
    private let extFilter = WielandtPeriodExtender()
    private let dcX = DCRemover()
    private let dcY = DCRemover()
    private let dcZ = DCRemover()

    // 1.0 - 8.0 Hz Crustal Body/Surface Bandpass at 30 Hz fs
    private let crustalLF = BiquadFilter(b0: 0.3073, b1: 0.0, b2: -0.3073, a1: -1.0857, a2: 0.3853)
    // >11.5 Hz Cultural Noise Highpass
    private let culturalHF = BiquadFilter(b0: 0.0872, b1: -0.1744, b2: 0.0872, a1: 1.0089, a2: 0.3577)
    // 0.12 - 1.50 Hz Teleseismic Long-Period Bandpass
    private let teleHP = BiquadFilter.butterworth(highpass: true, freq: 0.12, fs: 30.0)
    private let teleLP = BiquadFilter.butterworth(highpass: false, freq: 1.50, fs: 30.0)

    private var staLF: [Double] = []
    private var ltaLF: [Double] = []
    private var staHF: [Double] = []
    private var staTele: [Double] = []
    private var ltaTele: [Double] = []

    private var seq = 0
    private(set) var telemetry = LiveDSPTelemetry()

    func resetAll() {
        extFilter.reset()
        dcX.reset(); dcY.reset(); dcZ.reset()
        crustalLF.reset(); culturalHF.reset()
        teleHP.reset(); teleLP.reset()
        staLF.removeAll(keepingCapacity: true)
        ltaLF.removeAll(keepingCapacity: true)
        staHF.removeAll(keepingCapacity: true)
        staTele.removeAll(keepingCapacity: true)
        ltaTele.removeAll(keepingCapacity: true)
        telemetry = LiveDSPTelemetry()
    }

    func processTuple(_ raw: [Double]) -> ProcessedSample {
        let ts = raw[0]
        let geo = raw[1]
        let ax = dcX.process(raw[2])
        let ay = dcY.process(raw[3])
        let az = dcZ.process(raw[4])
        let ext05 = extFilter.process(geo)

        let totalG = sqrt(raw[2] * raw[2] + raw[3] * raw[3] + raw[4] * raw[4])
        let netPga = abs(totalG - 1.0)
        let mmi = Self.calculateMMI(pgaG: netPga, pgvUms: geo)

        // Crustal STA/LTA & LF/HF
        let lf = abs(crustalLF.process(geo))
        let hf = abs(culturalHF.process(geo))
        staLF.append(lf); if staLF.count > 20 { staLF.removeFirst() }
        staHF.append(hf); if staHF.count > 20 { staHF.removeFirst() }
        if !telemetry.localQuakeActive {
            ltaLF.append(lf); if ltaLF.count > 1350 { ltaLF.removeFirst() }
        }

        let meanStaLF = staLF.reduce(0, +) / Double(max(1, staLF.count))
        let meanLtaLF = ltaLF.count >= 60 ? max(0.55, ltaLF.reduce(0, +) / Double(ltaLF.count)) : 0.85
        let meanStaHF = max(0.15, staHF.reduce(0, +) / Double(max(1, staHF.count)))

        let ratio = meanStaLF / meanLtaLF
        let lfhf = meanStaLF / meanStaHF
        telemetry.staLtaRatio = ratio
        telemetry.lfHfRatio = lfhf
        telemetry.localQuakeActive = (netPga >= 0.0085) || (ratio >= 3.0 && abs(geo) >= 2.2 && lfhf >= 0.45)

        // Teleseismic 0.12 - 1.50 Hz STA/LTA
        let lpBand = abs(teleLP.process(teleHP.process(geo)))
        staTele.append(lpBand); if staTele.count > 90 { staTele.removeFirst() }
        if !telemetry.teleseismicActive {
            ltaTele.append(lpBand); if ltaTele.count > 1800 { ltaTele.removeFirst() }
        }
        let meanStaTele = staTele.reduce(0, +) / Double(max(1, staTele.count))
        let meanLtaTele = ltaTele.count >= 150 ? max(0.25, ltaTele.reduce(0, +) / Double(ltaTele.count)) : 0.45
        let teleRatio = meanStaTele / meanLtaTele
        telemetry.teleStaLtaRatio = teleRatio
        telemetry.teleseismicActive = (netPga < 0.008) && (teleRatio >= 3.2) && (abs(ext05) >= 1.45)

        seq += 1
        return ProcessedSample(
            id: seq, ts: ts, geo45: geo,
            ax: ax, ay: ay, az: az,
            ext05: ext05, netPga: netPga, mmi: mmi
        )
    }

    static func processBatchStateless(_ rawTuples: [[Double]]) -> [ProcessedSample] {
        let tempEngine = OnDeviceDSPEngine()
        return rawTuples.filter { $0.count >= 5 }.map { tempEngine.processTuple($0) }
    }

    static func calculateMMI(pgaG: Double, pgvUms: Double) -> Double {
        let effPga = max(0.0, pgaG - 0.0012)
        let effPgv = max(0.0, abs(pgvUms) - 1.2)
        var mmiPga = 1.0
        if effPga > 0.0002 {
            let lp = log10(effPga)
            mmiPga = effPga < 0.022 ? (3.66 * lp - 1.66) : (4.00 * lp + 2.20)
        }
        let pgvCms = effPgv * 0.0001
        var mmiPgv = 1.0
        if pgvCms > 0.00002 {
            let lv = log10(pgvCms)
            mmiPgv = pgvCms < 0.1 ? (2.10 * lv + 3.40) : (3.47 * lv + 2.35)
        }
        return min(10.0, max(1.0, max(mmiPga, mmiPgv)))
    }
}

/// On-device Radix-2 Cooley-Tukey STFT Spectrogram Generator (0.1 - 15.0 Hz)
enum OnDeviceSTFT {
    static let fftSize = 128
    static let winSize = 64

    private static let hannWin: [Double] = (0..<winSize).map {
        0.5 * (1.0 - cos((2.0 * .pi * Double($0)) / Double(winSize - 1)))
    }

    private static let bitRev: [Int] = {
        let bits = Int(log2(Double(fftSize)))
        return (0..<fftSize).map { i in
            var x = i, r = 0
            for _ in 0..<bits {
                r = (r << 1) | (x & 1)
                x >>= 1
            }
            return r
        }
    }()

    static func colorRGBA(_ mag: Double) -> (UInt8, UInt8, UInt8, UInt8) {
        let m = min(1.0, max(0.0, mag))
        let r: Double, g: Double, b: Double
        if m < 0.25 {
            let t = m / 0.25
            r = 0.03; g = 0.05 + 0.25 * t; b = 0.12 + 0.48 * t
        } else if m < 0.55 {
            let t = (m - 0.25) / 0.30
            r = 0.02 + 0.10 * t; g = 0.30 + 0.58 * t; b = 0.60 + 0.35 * t
        } else if m < 0.80 {
            let t = (m - 0.55) / 0.25
            r = 0.12 + 0.85 * t; g = 0.88 - 0.10 * t; b = 0.95 - 0.85 * t
        } else {
            let t = (m - 0.80) / 0.20
            r = 0.97 + 0.03 * t; g = 0.78 - 0.60 * t; b = 0.10
        }
        return (UInt8(r * 255), UInt8(g * 255), UInt8(b * 255), 255)
    }

    static func renderImage(samples: [ProcessedSample], tStart: Double, tEnd: Double, targetCols: Int) -> UIImage? {
        let visible = samples.filter { $0.ts >= (tStart - 2.5) && $0.ts <= (tEnd + 2.5) }
        guard visible.count >= 16 else { return nil }

        let dtTotal = max(0.1, visible.last!.ts - visible.first!.ts)
        let fs = max(10.0, min(100.0, Double(visible.count - 1) / dtTotal))
        let nyquist = fs * 0.5
        let maxFreqHz = 15.0
        let nBinsY = max(24, min(64, Int(round((maxFreqHz / nyquist) * Double(fftSize / 2)))))
        let cols = max(64, min(targetCols, 480))
        let tSpan = max(0.1, tEnd - tStart)
        let wLen = min(winSize, visible.count)

        var pixels = [UInt8](repeating: 0, count: cols * nBinsY * 4)
        var re = [Double](repeating: 0.0, count: fftSize)
        var im = [Double](repeating: 0.0, count: fftSize)

        var ptr = 0
        for c in 0..<cols {
            let targetT = tStart + ((Double(c) + 0.5) / Double(cols)) * tSpan
            while ptr < visible.count - 1 && visible[ptr].ts < targetT { ptr += 1 }
            let startIdx = max(0, min(visible.count - wLen, ptr - (wLen >> 1)))

            var meanVal = 0.0
            for i in 0..<wLen { meanVal += visible[startIdx + i].geo45 }
            meanVal /= Double(wLen)

            for i in 0..<fftSize { re[i] = 0; im[i] = 0 }
            for i in 0..<wLen {
                let w = wLen == winSize ? hannWin[i] : 0.5 * (1.0 - cos((2.0 * .pi * Double(i)) / Double(max(1, wLen - 1))))
                re[i] = (visible[startIdx + i].geo45 - meanVal) * w
            }

            for i in 0..<fftSize {
                let j = bitRev[i]
                if i < j { re.swapAt(i, j) }
            }

            var size = 2
            while size <= fftSize {
                let half = size >> 1
                let stepAngle = (-2.0 * .pi) / Double(size)
                let wStepR = cos(stepAngle)
                let wStepI = sin(stepAngle)
                var i = 0
                while i < fftSize {
                    var wR = 1.0, wI = 0.0
                    for k in 0..<half {
                        let even = i + k, odd = even + half
                        let tR = wR * re[odd] - wI * im[odd]
                        let tI = wR * im[odd] + wI * re[odd]
                        re[odd] = re[even] - tR
                        im[odd] = im[even] - tI
                        re[even] += tR
                        im[even] += tI
                        let nextWR = wR * wStepR - wI * wStepI
                        wI = wR * wStepI + wI * wStepR
                        wR = nextWR
                    }
                    i += size
                }
                size <<= 1
            }

            for b in 0..<nBinsY {
                let binIdx = b + 1
                let amp = sqrt(re[binIdx] * re[binIdx] + im[binIdx] * im[binIdx]) / (Double(wLen) * 0.25)
                let mag = min(1.0, log1p(amp * 0.65) / 3.4)
                let y = nBinsY - 1 - b
                let px = (y * cols + c) * 4
                let (r, g, bl, a) = colorRGBA(mag)
                pixels[px] = r
                pixels[px + 1] = g
                pixels[px + 2] = bl
                pixels[px + 3] = a
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                width: cols, height: nBinsY,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cols * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }

        return UIImage(cgImage: cgImage)
    }

    static func renderDrumHourImage(colsGrid: [[Double]?]) -> UIImage? {
        let nCols = colsGrid.count
        guard nCols > 0, let firstValid = colsGrid.compactMap({ $0 }).first, !firstValid.isEmpty else { return nil }
        let nBins = firstValid.count
        var pixels = [UInt8](repeating: 0, count: nCols * nBins * 4)

        for c in 0..<nCols {
            let bins = colsGrid[c]
            for b in 0..<nBins {
                let mag = (bins != nil && b < bins!.count) ? bins![b] : 0.0
                let (r, g, bl, a) = colorRGBA(mag)
                let y = nBins - 1 - b
                let px = (y * nCols + c) * 4
                pixels[px] = r
                pixels[px + 1] = g
                pixels[px + 2] = bl
                pixels[px + 3] = a
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                width: nCols, height: nBins,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: nCols * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }

        return UIImage(cgImage: cgImage)
    }
}