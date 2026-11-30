import SwiftUI

enum WaveformMode {
    case geo45, ext05, triaxial, mmi
}

struct OscilloscopeCard: View {
    let title: String
    let accent: Color
    let samples: [ProcessedSample]
    let mode: WaveformMode
    let minScale: Double
    let unit: String
    var height: CGFloat = 140

    @State private var zoom: CGFloat = 1.0
    @GestureState private var pinch: CGFloat = 1.0

    var body: some View {
        let effectiveZoom = max(1.0, min(14.0, zoom * pinch))
        let count = max(20, Int(Double(samples.count) / Double(effectiveZoom)))
        let slice = Array(samples.suffix(count))
        let peak = computePeak(slice)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(accent)
                Spacer()
                Text(String(format: "Peak %.2f%@", peak, unit))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                if effectiveZoom > 1.05 {
                    Button("1x") { zoom = 1.0 }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.25))
                        .foregroundColor(.cyan)
                        .cornerRadius(4)
                }
            }

            Canvas { ctx, size in
                let midY = size.height * 0.5
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: midY))
                grid.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(grid, with: .color(.white.opacity(0.09)), lineWidth: 1)

                guard slice.count >= 2 else { return }
                let t0 = slice.first!.ts
                let span = max(0.05, slice.last!.ts - t0)

                switch mode {
                case .geo45:
                    drawLine(&ctx, size, slice, t0, span, { $0.geo45 }, true, max(minScale, peak * 1.18), accent, 1.35)
                case .ext05:
                    drawLine(&ctx, size, slice, t0, span, { $0.ext05 }, true, max(minScale, peak * 1.18), accent, 1.4)
                case .triaxial:
                    let sc = max(minScale, peak * 1.18)
                    drawLine(&ctx, size, slice, t0, span, { $0.ax }, true, sc, Color(red: 0.94, green: 0.28, blue: 0.44), 1.1)
                    drawLine(&ctx, size, slice, t0, span, { $0.ay }, true, sc, Color(red: 0.02, green: 0.84, blue: 0.63), 1.1)
                    drawLine(&ctx, size, slice, t0, span, { $0.az }, true, sc, Color(red: 0.07, green: 0.54, blue: 0.70), 1.1)
                case .mmi:
                    drawLine(&ctx, size, slice, t0, span, { $0.mmi }, false, 10.0, accent, 1.45)
                }
            }
            .frame(height: height)
            .background(Color(red: 0.03, green: 0.05, blue: 0.10))
            .cornerRadius(8)
            .gesture(
                MagnificationGesture()
                    .updating($pinch) { val, st, _ in st = val }
                    .onEnded { val in zoom = max(1.0, min(14.0, zoom * val)) }
            )
        }
        .padding(10)
        .background(Color(red: 0.06, green: 0.09, blue: 0.16))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.10), lineWidth: 1))
        .cornerRadius(10)
    }

    private func computePeak(_ slice: [ProcessedSample]) -> Double {
        switch mode {
        case .geo45: return slice.map { abs($0.geo45) }.max() ?? 0
        case .ext05: return slice.map { abs($0.ext05) }.max() ?? 0
        case .triaxial: return slice.map { max(abs($0.ax), max(abs($0.ay), abs($0.az))) }.max() ?? 0
        case .mmi: return slice.map { $0.mmi }.max() ?? 1.0
        }
    }

    private func drawLine(
        _ ctx: inout GraphicsContext, _ size: CGSize, _ slice: [ProcessedSample],
        _ t0: Double, _ span: Double, _ val: (ProcessedSample) -> Double,
        _ symmetric: Bool, _ maxVal: Double, _ color: Color, _ width: CGFloat
    ) {
        var path = Path()
        for (i, s) in slice.enumerated() {
            let x = CGFloat((s.ts - t0) / span) * size.width
            let v = val(s)
            let y: CGFloat
            if symmetric {
                let norm = max(-1.0, min(1.0, v / max(1e-6, maxVal)))
                y = size.height * 0.5 - CGFloat(norm) * (size.height * 0.44)
            } else {
                let norm = max(0.0, min(1.0, (v - 1.0) / 9.0))
                y = size.height - 6 - CGFloat(norm) * (size.height - 12)
            }
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.stroke(path, with: .color(color), lineWidth: width)
    }
}

struct OnDeviceSpectrogramCard: View {
    let title: String
    let samples: [ProcessedSample]
    var height: CGFloat = 175

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(.yellow)
                Spacer()
                Text("0.1 – 15.0 Hz • ON-DEVICE FFT")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.gray)
            }

            GeometryReader { geo in
                let t0 = samples.first?.ts ?? 0
                let t1 = samples.last?.ts ?? 1
                if let img = OnDeviceSTFT.renderImage(
                    samples: samples, tStart: t0, tEnd: t1, targetCols: Int(geo.size.width)
                ) {
                    ZStack(alignment: .leading) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: geo.size.width, height: height)
                        VStack(alignment: .leading) {
                            Text("15 Hz")
                            Spacer()
                            Text("5 Hz")
                            Spacer()
                            Text("0.5 Hz")
                        }
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(4)
                    }
                } else {
                    Text("Collecting FFT window...")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: height)
            .background(Color(red: 0.03, green: 0.05, blue: 0.10))
            .cornerRadius(8)
        }
        .padding(10)
        .background(Color(red: 0.06, green: 0.09, blue: 0.16))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.10), lineWidth: 1))
        .cornerRadius(10)
    }
}

struct HelicorderDrumCanvas: View {
    let data: HelicorderResponse
    let showUSGS: Bool

    private let palette: [Color] = [
        Color(red: 0.0, green: 0.90, blue: 1.0),
        Color(red: 0.22, green: 0.74, blue: 0.97),
        Color(red: 0.51, green: 0.55, blue: 0.97),
        Color(red: 0.18, green: 0.83, blue: 0.75)
    ]

    var body: some View {
        let rows = min(96, data.geo.count)
        let rowH: CGFloat = 24
        Canvas { ctx, size in
            let leftMargin: CGFloat = 54
            let plotW = max(40, size.width - leftMargin - 8)
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"

            for l in 0..<rows {
                let hrIdx = l / 4
                let yTop = CGFloat(l) * rowH
                let yCenter = yTop + rowH * 0.5
                let rowDate = Date(timeIntervalSince1970: data.day_start_epoch + Double(l * 900))

                if hrIdx % 2 == 1 {
                    ctx.fill(Path(CGRect(x: leftMargin, y: yTop, width: plotW, height: rowH)),
                             with: .color(.white.opacity(0.025)))
                }

                let label = Text(fmt.string(from: rowDate))
                    .font(.system(size: 9, weight: l % 4 == 0 ? .bold : .regular, design: .monospaced))
                    .foregroundColor(l % 4 == 0 ? .white : .gray)
                ctx.draw(label, at: CGPoint(x: 26, y: yCenter))

                var base = Path()
                base.move(to: CGPoint(x: leftMargin, y: yCenter))
                base.addLine(to: CGPoint(x: leftMargin + plotW, y: yCenter))
                ctx.stroke(base, with: .color(.white.opacity(0.05)), lineWidth: 1)

                let pts = data.geo[l]
                let bins = pts.count / 2
                if bins > 1 {
                    var env = Path()
                    for b in 0..<bins {
                        let x = leftMargin + (CGFloat(b) + 0.5) / CGFloat(bins) * plotW
                        let yMin = yCenter - CGFloat(max(-11.0, min(11.0, pts[b * 2] * 1.1)))
                        let yMax = yCenter - CGFloat(max(-11.0, min(11.0, pts[b * 2 + 1] * 1.1)))
                        if b == 0 { env.move(to: CGPoint(x: x, y: yMin)) }
                        else { env.addLine(to: CGPoint(x: x, y: yMin)) }
                        env.addLine(to: CGPoint(x: x, y: yMax))
                    }
                    ctx.stroke(env, with: .color(palette[hrIdx % 4]), lineWidth: 1.0)
                }
            }

            if showUSGS, let markers = data.usgs_markers {
                for mk in markers {
                    let off = mk.arrival_epoch - data.day_start_epoch
                    guard off >= 0 && off < 86400 else { continue }
                    let row = Int(off / 900)
                    let frac = (off.truncatingRemainder(dividingBy: 900)) / 900.0
                    let x = leftMargin + CGFloat(frac) * plotW
                    let y0 = CGFloat(row) * rowH + 2
                    let col: Color = mk.status == "CAPTURED" ? .green : .yellow
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: y0))
                    tick.addLine(to: CGPoint(x: x, y: y0 + rowH - 4))
                    ctx.stroke(tick, with: .color(col), lineWidth: 1.5)
                }
            }
        }
        .frame(height: CGFloat(max(1, rows)) * rowH)
        .background(Color(red: 0.04, green: 0.06, blue: 0.12))
        .cornerRadius(10)
    }
}

struct SpectrogramDrumView: View {
    let data: Spectrogram24HResponse

    var body: some View {
        let fmt = DateFormatter()
        let _ = (fmt.dateFormat = "HH:mm")
        VStack(spacing: 6) {
            ForEach(0..<min(24, data.hours.count), id: \.self) { hr in
                let hrDate = Date(timeIntervalSince1970: data.day_start_epoch + Double(hr * 3600))
                HStack(spacing: 6) {
                    Text(fmt.string(from: hrDate))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 44, alignment: .leading)

                    if let img = OnDeviceSTFT.renderDrumHourImage(colsGrid: data.hours[hr]) {
                        Image(uiImage: img)
                            .resizable()
                            .interpolation(.high)
                            .frame(height: 62)
                            .cornerRadius(6)
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color(red: 0.04, green: 0.06, blue: 0.12))
                            .frame(height: 62)
                    }
                }
            }
        }
    }
}