import Foundation
import SwiftUI
import Combine

// MARK: - Telemetry & Status Models

struct SeismicSample: Identifiable, Codable, Equatable {
    var id: Double { t }
    let t: Double
    let v: Double
    let v_lp: Double
    let ax: Double
    let ay: Double
    let az: Double
    let mmi: Double

    enum CodingKeys: String, CodingKey {
        case t, ts
        case v, vel
        case v_lp, vel_lp
        case ax, ay, az
        case mmi
    }

    init(t: Double, v: Double, v_lp: Double = 0, ax: Double = 0, ay: Double = 0, az: Double = 0, mmi: Double = 1.0) {
        self.t = t
        self.v = v
        self.v_lp = v_lp
        self.ax = ax
        self.ay = ay
        self.az = az
        self.mmi = mmi
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.t = (try? c.decode(Double.self, forKey: .t))
            ?? (try? c.decode(Double.self, forKey: .ts))
            ?? Date().timeIntervalSince1970
        self.v = (try? c.decode(Double.self, forKey: .v))
            ?? (try? c.decode(Double.self, forKey: .vel))
            ?? 0.0
        self.v_lp = (try? c.decode(Double.self, forKey: .v_lp))
            ?? (try? c.decode(Double.self, forKey: .vel_lp))
            ?? self.v
        self.ax = (try? c.decode(Double.self, forKey: .ax)) ?? 0.0
        self.ay = (try? c.decode(Double.self, forKey: .ay)) ?? 0.0
        self.az = (try? c.decode(Double.self, forKey: .az)) ?? 0.0
        self.mmi = (try? c.decode(Double.self, forKey: .mmi)) ?? 1.0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(t, forKey: .t)
        try c.encode(v, forKey: .v)
        try c.encode(v_lp, forKey: .v_lp)
        try c.encode(ax, forKey: .ax)
        try c.encode(ay, forKey: .ay)
        try c.encode(az, forKey: .az)
        try c.encode(mmi, forKey: .mmi)
    }
}

struct SystemStatus: Codable {
    let cpu_temp_c: Double?
    let instant_sample_rate: Double?
    let storage_failover: Bool?
    let recording: Bool?
    let event_active: Bool?
    let sta_lta_ratio: Double?
}

struct PiTempResponse: Codable {
    let temp_c: Double?
    let unit: String?
    let throttle_c: Double?
}

struct WSStreamEnvelope: Codable {
    let samples: [SeismicSample]?
    let sample: SeismicSample?
    let status: SystemStatus?
}

struct ArchiveEntry: Identifiable, Codable, Hashable {
    var id: String { filename }
    let filename: String
    let size_mb: Double?
    let rows: Int?

    enum CodingKeys: String, CodingKey {
        case filename, file, name
        case size_mb
        case rows
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.filename = (try? c.decode(String.self, forKey: .filename))
            ?? (try? c.decode(String.self, forKey: .file))
            ?? (try? c.decode(String.self, forKey: .name))
            ?? "unknown.csv"
        self.size_mb = try? c.decode(Double.self, forKey: .size_mb)
        self.rows = try? c.decode(Int.self, forKey: .rows)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(filename, forKey: .filename)
        try c.encodeIfPresent(size_mb, forKey: .size_mb)
        try c.encodeIfPresent(rows, forKey: .rows)
    }
}

struct QuakeRecord: Identifiable, Codable {
    var id: String { "\(timestamp)-\(peak_vel)" }
    let timestamp: String
    let duration_s: Double?
    let peak_vel: Double
    let mmi: Double?
    let usgs_title: String?
    let usgs_mag: Double?
    let usgs_dist_km: Double?

    enum CodingKeys: String, CodingKey {
        case timestamp, time, start_time
        case duration_s, duration
        case peak_vel, max_vel
        case mmi
        case usgs_title, usgs_mag, usgs_dist_km
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.timestamp = (try? c.decode(String.self, forKey: .timestamp))
            ?? (try? c.decode(String.self, forKey: .time))
            ?? (try? c.decode(String.self, forKey: .start_time))
            ?? "Unknown Time"
        self.duration_s = (try? c.decode(Double.self, forKey: .duration_s))
            ?? (try? c.decode(Double.self, forKey: .duration))
        self.peak_vel = (try? c.decode(Double.self, forKey: .peak_vel))
            ?? (try? c.decode(Double.self, forKey: .max_vel))
            ?? 0.0
        self.mmi = try? c.decode(Double.self, forKey: .mmi)
        self.usgs_title = try? c.decode(String.self, forKey: .usgs_title)
        self.usgs_mag = try? c.decode(Double.self, forKey: .usgs_mag)
        self.usgs_dist_km = try? c.decode(Double.self, forKey: .usgs_dist_km)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encodeIfPresent(duration_s, forKey: .duration_s)
        try c.encode(peak_vel, forKey: .peak_vel)
        try c.encodeIfPresent(mmi, forKey: .mmi)
        try c.encodeIfPresent(usgs_title, forKey: .usgs_title)
        try c.encodeIfPresent(usgs_mag, forKey: .usgs_mag)
        try c.encodeIfPresent(usgs_dist_km, forKey: .usgs_dist_km)
    }
}

// MARK: - Live Telemetry & REST Store

@MainActor
final class ObservatorySocketStore: ObservableObject {
    @AppStorage("stationBaseURL") var stationBaseURL: String = "https://seismicstation.tail10b9bb.ts.net"
    @AppStorage("barkDeviceKey") var barkDeviceKey: String = ""

    // Rolling 30-second live window @ 30 Hz = 900 samples
    @Published var liveSamples: [SeismicSample] = []
    @Published var archiveSamples: [SeismicSample] = []
    @Published var archives: [ArchiveEntry] = []
    @Published var quakes: [QuakeRecord] = []

    // Header telemetry & hardware badges
    @Published var cpuTempC: Double? = nil
    @Published var isConnected: Bool = false
    @Published var isRecordingEvent: Bool = false
    @Published var isUSBHealthy: Bool = true
    @Published var sampleRateHz: Double = 30.0
    @Published var staLtaRatio: Double = 1.0
    @Published var statusMessage: String = "Connecting..."
    @Published var isLoadingArchive: Bool = false

    private let maxLiveSamples = 900
    private var webSocketTask: URLSessionWebSocketTask?
    private var statusTimer: Timer?
    private var fallbackPollTimer: Timer?
    private var reconnectWorkItem: DispatchWorkItem?
    private var isStopped = false

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func start() {
        isStopped = false
        connectWebSocket()
        startStatusPolling()
        Task {
            await bootstrapHistory()
            await refreshSystemAndTemp()
            await fetchArchives()
            await fetchQuakes()
        }
    }

    func stop() {
        isStopped = true
        reconnectWorkItem?.cancel()
        statusTimer?.invalidate()
        statusTimer = nil
        fallbackPollTimer?.invalidate()
        fallbackPollTimer = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
    }

    func reconnectNow() {
        stop()
        start()
    }

    // MARK: - URL Helpers

    private var cleanBaseURL: String {
        stationBaseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
    }

    private func endpointURL(_ path: String) -> URL? {
        URL(string: cleanBaseURL + path)
    }

    private func webSocketURL() -> URL? {
        var wsString = cleanBaseURL
        if wsString.hasPrefix("https://") {
            wsString = "wss://" + wsString.dropFirst("https://".count)
        } else if wsString.hasPrefix("http://") {
            wsString = "ws://" + wsString.dropFirst("http://".count)
        }
        return URL(string: wsString + "/ws")
    }

    // MARK: - WebSocket Live Ingestion

    private func connectWebSocket() {
        guard !isStopped, let url = webSocketURL() else { return }
        webSocketTask?.cancel(with: .goingAway, reason: nil)

        let task = session.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()
        receiveNextMessage(on: task)
    }

    private func receiveNextMessage(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                switch result {
                case .success(let message):
                    self.isConnected = true
                    self.statusMessage = "Live 30 Hz"
                    self.stopFallbackHistoryPoll()
                    self.handleWebSocketMessage(message)
                    self.receiveNextMessage(on: task)

                case .failure(let error):
                    self.isConnected = false
                    self.statusMessage = "Reconnecting (\(error.localizedDescription))"
                    self.startFallbackHistoryPoll()
                    self.scheduleWebSocketReconnect()
                }
            }
        }
    }

    private func scheduleWebSocketReconnect() {
        reconnectWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.connectWebSocket()
            }
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private func handleWebSocketMessage(_ message: URLSessionWebSocketTask.Message) {
        let data: Data?
        switch message {
        case .string(let text):
            data = text.data(using: .utf8)
        case .data(let raw):
            data = raw
        @unknown default:
            data = nil
        }

        guard let payload = data else { return }
        let decoder = JSONDecoder()

        if let envelope = try? decoder.decode(WSStreamEnvelope.self, from: payload) {
            if let batch = envelope.samples, !batch.isEmpty {
                appendLiveSamples(batch)
            } else if let single = envelope.sample {
                appendLiveSamples([single])
            }
            if let st = envelope.status {
                applySystemStatus(st)
            }
            return
        }

        if let single = try? decoder.decode(SeismicSample.self, from: payload) {
            appendLiveSamples([single])
            return
        }

        if let batch = try? decoder.decode([SeismicSample].self, from: payload), !batch.isEmpty {
            appendLiveSamples(batch)
        }
    }

    private func appendLiveSamples(_ incoming: [SeismicSample]) {
        guard !incoming.isEmpty else { return }
        var combined = liveSamples
        if let lastT = combined.last?.t {
            let fresh = incoming.filter { $0.t > lastT }
            combined.append(contentsOf: fresh)
        } else {
            combined.append(contentsOf: incoming)
        }
        if combined.count > maxLiveSamples {
            combined.removeFirst(combined.count - maxLiveSamples)
        }
        liveSamples = combined
    }

    // MARK: - History Bootstrap & Fallback Poll

    func bootstrapHistory() async {
        guard let url = endpointURL("/api/history?limit=900") else { return }
        do {
            let (data, _) = try await session.data(from: url)
            let decoded = try JSONDecoder().decode([SeismicSample].self, from: data)
            if !decoded.isEmpty {
                liveSamples = Array(decoded.suffix(maxLiveSamples))
                isConnected = true
                statusMessage = "Live 30 Hz"
            }
        } catch {
            statusMessage = "Offline"
        }
    }

    private func startFallbackHistoryPoll() {
        guard fallbackPollTimer == nil else { return }
        fallbackPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.bootstrapHistory()
            }
        }
    }

    private func stopFallbackHistoryPoll() {
        fallbackPollTimer?.invalidate()
        fallbackPollTimer = nil
    }

    // MARK: - Pi Core Temp (°C) & System Status Polling

    private func startStatusPolling() {
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshSystemAndTemp()
            }
        }
    }

    func refreshSystemAndTemp() async {
        // 1. Poll /api/system-status
        if let statusURL = endpointURL("/api/system-status") {
            if let (data, _) = try? await session.data(from: statusURL),
               let status = try? JSONDecoder().decode(SystemStatus.self, from: data) {
                applySystemStatus(status)
            }
        }

        // 2. Poll dedicated lightweight /api/pi-temp endpoint (degrees Centigrade)
        if let tempURL = endpointURL("/api/pi-temp") {
            if let (data, _) = try? await session.data(from: tempURL),
               let tempPayload = try? JSONDecoder().decode(PiTempResponse.self, from: data),
               let tempC = tempPayload.temp_c {
                self.cpuTempC = tempC
            }
        }
    }

    private func applySystemStatus(_ st: SystemStatus) {
        if let t = st.cpu_temp_c {
            cpuTempC = t
        }
        if let sr = st.instant_sample_rate, sr > 0 {
            sampleRateHz = sr
        }
        if let failover = st.storage_failover {
            isUSBHealthy = !failover
        }
        if let rec = st.recording {
            isRecordingEvent = rec
        } else if let active = st.event_active {
            isRecordingEvent = active
        }
        if let ratio = st.sta_lta_ratio {
            staLtaRatio = ratio
        }
    }

    // MARK: - Archives, Quakes & Bark Enrollment

    func fetchArchives() async {
        guard let url = endpointURL("/api/archives") else { return }
        if let (data, _) = try? await session.data(from: url),
           let list = try? JSONDecoder().decode([ArchiveEntry].self, from: data) {
            archives = list
        }
    }

    func loadArchiveWindow(file: String, startTime: String, durationMinutes: Int) async {
        let tzOffset = -TimeZone.current.secondsFromGMT() / 60
        let encodedFile = file.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? file
        let encodedStart = startTime.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? startTime
        guard let url = endpointURL("/api/archive-data?file=\(encodedFile)&start_time=\(encodedStart)&duration_minutes=\(durationMinutes)&tz_offset_min=\(tzOffset)") else {
            return
        }

        isLoadingArchive = true
        defer { isLoadingArchive = false }

        if let (data, _) = try? await session.data(from: url),
           let samples = try? JSONDecoder().decode([SeismicSample].self, from: data) {
            archiveSamples = samples
        }
    }

    func fetchQuakes() async {
        guard let url = endpointURL("/api/quakes") else { return }
        if let (data, _) = try? await session.data(from: url),
           let list = try? JSONDecoder().decode([QuakeRecord].self, from: data) {
            quakes = list
        }
    }

    func subscribeBark(key: String) async -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = endpointURL("/api/bark/subscribe") else { return false }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["key": trimmed])

        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                barkDeviceKey = trimmed
                return true
            }
        } catch {}
        return false
    }
}