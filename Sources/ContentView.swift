import SwiftUI

// MARK: - Anchored Pi Core Temp Badge (°C)

struct CoreTempPill: View {
    let tempC: Double?

    /// Blue: Normal (<55.0°C) | Orange: Higher (55.0–59.9°C) | Red: Throttling (≥60.0°C)
    private var badgeColor: Color {
        guard let t = tempC else { return Color(red: 0.22, green: 0.74, blue: 0.97) }
        if t >= 60.0 {
            return Color(red: 0.94, green: 0.27, blue: 0.27) // Red: Throttling temp
        } else if t >= 55.0 {
            return Color(red: 0.98, green: 0.45, blue: 0.09) // Orange: Higher temp
        } else {
            return Color(red: 0.22, green: 0.74, blue: 0.97) // Blue: Normal temp
        }
    }

    private var formattedCentigrade: String {
        guard let t = tempC else { return "--.-°C" }
        return String(format: "%.1f°C", t)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "cpu")
                .font(.system(size: 10, weight: .bold))
            Text(formattedCentigrade)
                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(width: 82, height: 24)
        .background(badgeColor.opacity(0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(badgeColor, lineWidth: 1)
        )
        .foregroundColor(badgeColor)
        .cornerRadius(5)
        .accessibilityLabel("Pi Core Temperature \(formattedCentigrade)")
    }
}

// MARK: - Anchored Top Observatory Header

struct LiveStatusHeader: View {
    @ObservedObject var store: ObservatorySocketStore

    private var stateLabel: String {
        store.isRecordingEvent ? "RECORDING" : "IDLE"
    }

    private var stateColor: Color {
        store.isRecordingEvent
            ? Color(red: 0.94, green: 0.27, blue: 0.27)
            : Color(red: 0.58, green: 0.64, blue: 0.72)
    }

    private var usbColor: Color {
        store.isUSBHealthy
            ? Color(red: 0.20, green: 0.83, blue: 0.60)
            : Color(red: 0.94, green: 0.27, blue: 0.27)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isConnected ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text("RIVERSIDE OBSERVATORY")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                Text(String(format: "%.1f Hz • STA/LTA %.2f", store.sampleRateHz, store.staLtaRatio))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(.gray)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            // Anchored right-side cluster: [Core Temp °C] -> 12pt space -> [IDLE / RECORDING] -> 6pt -> [USB]
            HStack(spacing: 0) {
                CoreTempPill(tempC: store.cpuTempC)

                Spacer()
                    .frame(width: 12)

                // Fixed-width state pill so IDLE <-> RECORDING never shifts CoreTempPill
                Text(stateLabel)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .lineLimit(1)
                    .frame(width: 88, height: 24)
                    .background(stateColor.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(stateColor, lineWidth: 1)
                    )
                    .foregroundColor(stateColor)
                    .cornerRadius(5)

                Spacer()
                    .frame(width: 6)

                Text(store.isUSBHealthy ? "USB" : "SD!")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .lineLimit(1)
                    .frame(width: 44, height: 24)
                    .background(usbColor.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(usbColor, lineWidth: 1)
                    )
                    .foregroundColor(usbColor)
                    .cornerRadius(5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.06, green: 0.09, blue: 0.14))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(Color.white.opacity(0.08)),
            alignment: .bottom
        )
    }
}

// MARK: - High-Speed Canvas Waveform Card

struct WaveformChannelCard: View {
    let title: String
    let unit: String
    let values: [Double]
    let lineColor: Color
    let minHalfScale: Double

    private var peakValue: Double {
        values.map { abs($0) }.max() ?? 0.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(lineColor)
                Spacer()
                Text(String(format: "PEAK: %.2f %@", peakValue, unit))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.gray)
                    .monospacedDigit()
            }

            Canvas { context, size in
                let midY = size.height / 2.0

                // Center zero baseline
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: midY))
                baseline.addLine(to: CGPoint(x: size.width, y: midY))
                context.stroke(baseline, with: .color(Color.white.opacity(0.10)), lineWidth: 1)

                guard values.count >= 2 else { return }

                let dynamicMax = max(minHalfScale, peakValue * 1.15)
                let stepX = size.width / CGFloat(values.count - 1)

                var trace = Path()
                for (idx, val) in values.enumerated() {
                    let x = CGFloat(idx) * stepX
                    let norm = max(-1.0, min(1.0, val / dynamicMax))
                    let y = midY - CGFloat(norm) * (midY - 4.0)
                    if idx == 0 {
                        trace.move(to: CGPoint(x: x, y: y))
                    } else {
                        trace.addLine(to: CGPoint(x: x, y: y))
                    }
                }

                context.stroke(trace, with: .color(lineColor), lineWidth: 1.4)
            }
            .frame(height: 92)
            .background(Color(red: 0.03, green: 0.05, blue: 0.08))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .padding(10)
        .background(Color(red: 0.07, green: 0.10, blue: 0.16))
        .cornerRadius(8)
    }
}

// MARK: - Main ContentView

struct ContentView: View {
    @StateObject private var store = ObservatorySocketStore()

    @State private var selectedFile: String = ""
    @State private var startTimeInput: String = "00:00"
    @State private var durationMinutes: Int = 30
    @State private var barkKeyInput: String = ""
    @State private var barkStatusText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            LiveStatusHeader(store: store)

            TabView {
                // TAB 1: Live 30-Second Scope
                ScrollView {
                    VStack(spacing: 10) {
                        WaveformChannelCard(
                            title: "LGT-4.5C SHORT-PERIOD VELOCITY (4.5 HZ)",
                            unit: "µm/s",
                            values: store.liveSamples.map(\.v),
                            lineColor: Color(red: 0.22, green: 0.74, blue: 0.97),
                            minHalfScale: 10.0
                        )

                        WaveformChannelCard(
                            title: "PERIOD-EXTENDED VELOCITY (0.5 HZ)",
                            unit: "µm/s",
                            values: store.liveSamples.map(\.v_lp),
                            lineColor: Color(red: 0.20, green: 0.83, blue: 0.60),
                            minHalfScale: 10.0
                        )

                        WaveformChannelCard(
                            title: "ADXL355 VERTICAL ACCELERATION (Z)",
                            unit: "mg",
                            values: store.liveSamples.map(\.az),
                            lineColor: Color(red: 0.98, green: 0.75, blue: 0.14),
                            minHalfScale: 5.0
                        )

                        WaveformChannelCard(
                            title: "INSTRUMENTAL INTENSITY (MMI)",
                            unit: "MMI",
                            values: store.liveSamples.map(\.mmi),
                            lineColor: Color(red: 0.96, green: 0.45, blue: 0.71),
                            minHalfScale: 3.0
                        )
                    }
                    .padding(12)
                }
                .background(Color(red: 0.04, green: 0.06, blue: 0.10))
                .tabItem {
                    Label("30S Scope", systemImage: "waveform.path.ecg")
                }

                // TAB 2: USB Archive Viewer
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("USB ARCHIVE PLAYBACK")
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundColor(.white)

                        if store.archives.isEmpty {
                            Text("No archive files loaded yet.")
                                .font(.caption)
                                .foregroundColor(.gray)
                        } else {
                            Picker("Archive File", selection: $selectedFile) {
                                ForEach(store.archives) { item in
                                    Text(item.filename).tag(item.filename)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(.cyan)
                        }

                        HStack(spacing: 10) {
                            TextField("Start HH:MM", text: $startTimeInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))

                            Picker("Window", selection: $durationMinutes) {
                                Text("15m").tag(15)
                                Text("30m").tag(30)
                                Text("60m").tag(60)
                            }
                            .pickerStyle(.segmented)
                        }

                        Button {
                            let target = selectedFile.isEmpty ? (store.archives.last?.filename ?? "") : selectedFile
                            Task {
                                await store.loadArchiveWindow(
                                    file: target,
                                    startTime: startTimeInput,
                                    durationMinutes: durationMinutes
                                )
                            }
                        } label: {
                            HStack {
                                Spacer()
                                if store.isLoadingArchive {
                                    ProgressView()
                                        .tint(.black)
                                } else {
                                    Text("LOAD ARCHIVE WINDOW")
                                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                }
                                Spacer()
                            }
                            .padding(.vertical, 10)
                            .background(Color.cyan)
                            .foregroundColor(.black)
                            .cornerRadius(6)
                        }

                        if !store.archiveSamples.isEmpty {
                            WaveformChannelCard(
                                title: "ARCHIVE VELOCITY (\(store.archiveSamples.count) SAMPLES)",
                                unit: "µm/s",
                                values: store.archiveSamples.map(\.v),
                                lineColor: .cyan,
                                minHalfScale: 10.0
                            )
                        }
                    }
                    .padding(12)
                }
                .background(Color(red: 0.04, green: 0.06, blue: 0.10))
                .tabItem {
                    Label("Archive", systemImage: "externaldrive.fill")
                }

                // TAB 3: Detected Events & USGS Matches
                List {
                    if store.quakes.isEmpty {
                        Text("No triggered seismic events recorded.")
                            .foregroundColor(.gray)
                            .listRowBackground(Color(red: 0.07, green: 0.10, blue: 0.16))
                    } else {
                        ForEach(store.quakes) { quake in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(quake.timestamp)
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                    Spacer()
                                    Text(String(format: "%.1f µm/s", quake.peak_vel))
                                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                        .foregroundColor(.orange)
                                }
                                if let title = quake.usgs_title {
                                    Text(title)
                                        .font(.caption)
                                        .foregroundColor(.cyan)
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(Color(red: 0.07, green: 0.10, blue: 0.16))
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color(red: 0.04, green: 0.06, blue: 0.10))
                .refreshable {
                    await store.fetchQuakes()
                }
                .tabItem {
                    Label("Events", systemImage: "bell.badge.waveform")
                }

                // TAB 4: Station Settings & Pi Thermal Status
                Form {
                    Section("RASPBERRY PI ENDPOINT") {
                        TextField("Station URL", text: $store.stationBaseURL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .font(.system(.callout, design: .monospaced))

                        Button("Reconnect Stream") {
                            store.reconnectNow()
                        }
                        .foregroundColor(.cyan)
                    }

                    Section("PI HARDWARE TELEMETRY") {
                        HStack {
                            Text("Core Temperature")
                            Spacer()
                            Text(store.cpuTempC.map { String(format: "%.1f°C", $0) } ?? "--.-°C")
                                .font(.system(.body, design: .monospaced))
                                .foregroundColor((store.cpuTempC ?? 0) >= 60.0 ? .red : ((store.cpuTempC ?? 0) >= 55.0 ? .orange : .cyan))
                        }
                        HStack {
                            Text("USB Archive Mount")
                            Spacer()
                            Text(store.isUSBHealthy ? "Mounted (RW)" : "SD Failover Active")
                                .foregroundColor(store.isUSBHealthy ? .green : .red)
                        }
                    }

                    Section("BARK CRITICAL ALERTS") {
                        TextField("Bark Device Key", text: $barkKeyInput)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)

                        Button("Subscribe This Device") {
                            Task {
                                let ok = await store.subscribeBark(key: barkKeyInput)
                                barkStatusText = ok ? "Subscribed to Pi P-wave alerts." : "Subscription failed — check URL/key."
                            }
                        }
                        .foregroundColor(.cyan)

                        if !barkStatusText.isEmpty {
                            Text(barkStatusText)
                                .font(.caption)
                                .foregroundColor(.gray)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color(red: 0.04, green: 0.06, blue: 0.10))
                .tabItem {
                    Label("Station", systemImage: "gearshape.fill")
                }
            }
            .tint(.cyan)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            barkKeyInput = store.barkDeviceKey
            store.start()
        }
        .onChange(of: store.archives) { _, list in
            if selectedFile.isEmpty, let latest = list.last?.filename {
                selectedFile = latest
            }
        }
    }
}