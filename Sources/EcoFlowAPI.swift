import Foundation
import CryptoKit

struct EFStatus {
    let inW: Double
    let outW: Double
    let soc: Int?
    let remainWh: Int?
    let capacityWh: Int?
    let deviceLabel: String
    /// Smoothed (inW - outW) used for time estimates so they don't jump with every watt flicker.
    var smoothedNetW: Double? = nil
    /// Per-pack breakdown, filled only when an extra battery is attached (main pack first).
    var packs: [BatteryPack] = []
    /// Net power at the packs (+ charging, − discharging), set only with an extra battery attached:
    /// there, port watts can't tell external power from the transfer between packs.
    var batteryW: Double? = nil
    /// Voltage at the AC input (V), when the device reports it. Tells a power cut (0 V) apart from
    /// a connected grid that simply isn't charging, e.g. at the charge limit with nothing drawing.
    var gridV: Double? = nil
    /// Charge limit set on the device (%), when below 100.
    var chargeLimit: Int? = nil
    /// Where the energy stops for the user (%): AC output cutoff while AC is in use, else the
    /// battery's own discharge floor. `floorIsAC` says which one it is.
    var dischargeFloor: Int? = nil
    var floorIsAC = false
    /// Battery health (%) and charge cycles of the main pack, when reported.
    var soh: Int? = nil
    var cycles: Int? = nil
    /// Temperature of the main pack (°C), when reported.
    var tempC: Int? = nil
    /// Active faults reported by the device: module name and its code. Empty when all is well.
    var faults: [(name: String, code: Int)] = []

    /// Some external power is available: watts coming in, or a live grid on the AC input.
    var hasInputPower: Bool { inW > 0 || (gridV ?? 0) >= 80 }

    var socLabel: String { soc.map { "\($0)%" } ?? "—" }
    var socProgress: Double { soc.map { Double($0) / 100.0 } ?? 0 }

    private var netW: Double { smoothedNetW ?? batteryW ?? (inW - outW) }

    /// Below this the pack is idle: BMS current readings drift by a few watts (a DELTA Pro on the
    /// grid with nothing plugged in reported −7 W), which would show estimates of hundreds of hours.
    private static let idleW: Double = 10

    /// Wh per percent of charge. Working in percent keeps the limits exact: the BMS Wh figures
    /// (design mAh × present volts) don't line up with the device's own percentage.
    private var whPerPct: Double? {
        guard let r = remainWh, let s = soc, s > 0 else { return nil }
        return Double(r) / Double(s)
    }

    /// Energy left before the floor, or all of it when the floor or percentage is unknown.
    private var usableWh: Double? {
        guard let r = remainWh else { return nil }
        guard let f = dischargeFloor, let per = whPerPct else { return Double(r) }
        return Double(r) - per * Double(f)
    }

    var timeToEmptyMin: Int? {
        let net = -netW
        guard let u = usableWh, u > 0, net > Self.idleW else { return nil }
        return Int(u / net * 60)
    }

    var timeToFullMin: Int? {
        let net = netW
        guard net > Self.idleW, let r = remainWh else { return nil }
        let missing: Double
        if let per = whPerPct {
            missing = per * Double(chargeLimit ?? 100) - Double(r)
        } else if let c = capacityWh {
            missing = Double(c - r)
        } else { return nil }
        return missing > 0 ? Int(missing / net * 60) : nil
    }

    func fmtTime(_ min: Int) -> String {
        let h = min / 60, m = min % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    /// The time line, split in two: the estimate, and an optional dimmer note on what it counts to.
    var timeParts: (main: String, note: String?) {
        if let t = timeToFullMin {
            return ("Full in \(fmtTime(t))", chargeLimit.map { "to the \($0)% limit" })
        }
        if let t = timeToEmptyMin {
            return ("\(fmtTime(t)) remaining",
                    dischargeFloor.map { floorIsAC ? "until AC off at \($0)%" : "until shutoff at \($0)%" })
        }
        if remainWh == nil { return ("Calculating…", nil) }
        if let l = chargeLimit, let s = soc, s >= l, hasInputPower {
            return ("Charged to \(l)% limit", "on input power")
        }
        // Battery idle: input covers the load, or nothing runs.
        return (hasInputPower ? "On input power" : "No input power", nil)
    }

    var timeLabel: String {
        let p = timeParts
        return p.note.map { "\(p.main) · \($0)" } ?? p.main
    }

    var hasTimeEstimate: Bool { timeToFullMin != nil || timeToEmptyMin != nil }
}

/// One battery pack: the main unit's built-in pack or an attached extra battery.
struct BatteryPack {
    let name: String
    let soc: Int?
    let remainWh: Int?
    let capacityWh: Int?
    var soh: Int? = nil
    var cycles: Int? = nil
    var tempC: Int? = nil
}

struct MQTTCredentials {
    let url:      String
    let port:     Int
    let username: String
    let password: String
    let clientId: String
    let topic:    String
}

final class EcoFlowAPI {
    let accessKey: String
    let secretKey: String
    let serial:    String

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    init(accessKey: String, secretKey: String, serial: String) {
        self.accessKey = accessKey
        self.secretKey = secretKey
        self.serial    = serial
    }

    // MARK: – REST

    /// Every quota key parseStatus can read, across supported models.
    static let relevantKeys: [String] = [
        "pd.wattsInSum", "pd.wattsOutSum", "pd.wattsOut", "pd.soc",
        "inv.inputWatts", "inv.outputWatts", "mppt.inWatts",
        "bms_emsStatus.lcdShowSoc", "bms_bmsStatus.soc",
        "bms_bmsStatus.remainCap", "bms_bmsStatus.designCap", "bms_bmsStatus.vol", "bms_bmsStatus.amp",
        "bmsMaster.f32ShowSoc", "bmsMaster.soc", "bmsMaster.inputWatts", "bmsMaster.outputWatts",
        "bmsMaster.remainCap", "bmsMaster.designCap", "bmsMaster.vol", "bmsMaster.amp",
        "ems.lcdShowSoc", "inv.acInVol",
        "bms_emsStatus.maxChargeSoc", "bms_emsStatus.minDsgSoc", "ems.maxChargeSoc", "ems.minDsgSoc",
        "pd.errCode", "inv.errCode", "mppt.faultCode", "bms_bmsStatus.bmsFault", "bmsMaster.bmsFault",
        "pd.minAcoutSoc", "bms_bmsStatus.soh", "bms_bmsStatus.cycles", "bmsMaster.soh", "bmsMaster.cycles",
        "bms_bmsStatus.temp", "bmsMaster.temp",
        "cmsBattSoc", "ems.soc", "soc", "powInSumW", "powOutSumW",
        "wattsInSum", "wattsOutSum", "inputWatts", "outputWatts", "inputPower", "outputPower",
    ] + slavePrefixes.flatMap { p in ["soc", "remainCap", "designCap", "vol", "amp", "soh", "cycles", "temp", "bmsFault"].map { p + $0 } }

    /// Where an attached extra battery reports: bms_slave on a DELTA 2,
    /// bms_slave_bmsSlaveStatus_N on a DELTA 2 Max (up to two extra batteries),
    /// bmsSlaveN on a DELTA Pro / DELTA Max (first generation).
    static let slavePrefixes = ["bms_slave.", "bms_slave_bmsSlaveStatus_1.", "bms_slave_bmsSlaveStatus_2.",
                                "bmsSlave1.", "bmsSlave2."]

    /// Full quota (~260 fields). Used on connect, manual refresh and diagnostics.
    func fetchAllQuota() async throws -> [String: Any] {
        let json = try await ecoflowJSON(method: "GET", path: "/iot-open/sign/device/quota/all",
                                         query: ["sn": serial])
        return try quotaData(json)
    }

    /// Only the requested keys (~300 bytes instead of ~6.6 KB).
    func fetchQuota(keys: [String]) async throws -> [String: Any] {
        let body: [String: Any] = ["sn": serial, "params": ["quotas": keys]]
        let json = try await ecoflowJSON(method: "POST", path: "/iot-open/sign/device/quota", body: body)
        return try quotaData(json)
    }

    /// Live check used by Setup. Requires a non-empty quota so a wrong SN cannot pass.
    func verifyCredentials() async throws {
        if try await fetchAllQuota().isEmpty {
            throw ecoError(code: 1, message: "No data for this serial number. Check the device SN.")
        }
    }

    private func quotaData(_ json: [String: Any]) throws -> [String: Any] {
        try requireOK(json)
        guard let q = json["data"] as? [String: Any] else { throw ecoError(code: 1, message: "API error") }
        return q
    }

    // MARK: – MQTT credentials

    func fetchMQTTCredentials() async throws -> MQTTCredentials {
        let json = try await ecoflowJSON(method: "GET", path: "/iot-open/sign/certification")
        try requireOK(json)
        guard
            let d        = json["data"] as? [String: Any],
            let url      = d["url"] as? String,
            let port     = Self.intValue(d["port"]),
            let username = d["certificateAccount"] as? String,
            let password = d["certificatePassword"] as? String
        else {
            throw ecoError(code: 2, message: "MQTT certification failed")
        }
        let clientId = "ANDROID_\(username)_\(Int.random(in: 100_000...999_999))"
        let topic    = "/open/\(username)/\(serial)/quota"
        return MQTTCredentials(url: url, port: port, username: username,
                               password: password, clientId: clientId, topic: topic)
    }

    // MARK: – Diagnostics

    func fetchRawFields() async throws -> String {
        let q = try await fetchAllQuota()
        var lines = ["Fields: \(q.count)", ""]
        for key in q.keys.sorted() {
            if let n = q[key] as? NSNumber { lines.append("\(key): \(n)") }
        }
        lines.append(""); lines.append("Array/object fields:")
        for key in q.keys.sorted() {
            if q[key] is [Any] || q[key] is [String: Any] { lines.append("  \(key)") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: – MQTT message normalization

    // The open MQTT feed sends module fields without the REST prefix and names the module
    // in `typeCode`; map them back so MQTT and REST share one key space.
    private static let typeCodePrefix: [String: String] = [
        "pdStatus":   "pd.",
        "invStatus":  "inv.",
        "mpptStatus": "mppt.",
        "bmsStatus":  "bms_bmsStatus.",
        "emsStatus":  "bms_emsStatus.",
        "bmsInfo":    "bms_bmsInfo.",
        "kitInfo":    "bms_kitInfo.",
        "bmsSlaveStatus":   "bms_slave.",
        "bmsSlaveStatus_1": "bms_slave_bmsSlaveStatus_1.",
        "bmsSlaveStatus_2": "bms_slave_bmsSlaveStatus_2.",
    ]

    /// Numeric fields of an MQTT quota message, keyed like the REST quota. Nil for
    /// command/ack messages that carry no device state.
    static func normalizeMQTT(_ json: [String: Any]) -> [String: Any]? {
        guard let params = (json["params"] ?? json["param"]) as? [String: Any] else { return nil }
        let typeCode = json["typeCode"] as? String
        if typeCode == nil && json["instructCode"] != nil { return nil }
        let prefix = typeCode.flatMap { typeCodePrefix[$0] } ?? ""
        var out: [String: Any] = [:]
        for (k, v) in params where v is NSNumber {
            out[k.contains(".") ? k : prefix + k] = v
        }
        return out.isEmpty ? nil : out
    }

    // MARK: – Status parsing (shared by REST and MQTT)

    static func parseStatus(from q: [String: Any]) -> EFStatus {
        func d(_ k: String) -> Double { (q[k] as? NSNumber)?.doubleValue ?? 0 }
        func dOpt(_ keys: String...) -> Double? { keys.compactMap { (q[$0] as? NSNumber)?.doubleValue }.first }

        // DELTA Pro and first-gen DELTA Max: ems.* for the whole system, bmsMaster.* for the built-in
        // pack, bmsSlaveN.* for extra batteries. They also report inv.* and mppt.* like a DELTA 2,
        // and bmsMaster.* like a DELTA 3, so they are recognised first.
        let isProGen = q["ems.lcdShowSoc"] != nil
        let isDelta2 = !isProGen && (q["mppt.inWatts"] != nil || q["inv.inputWatts"] != nil)
        let isDelta3 = !isProGen && (q["bmsMaster.inputWatts"] != nil || q["powInSumW"] != nil)

        // ems.lcdShowSoc is the system total; bmsMaster.* covers the built-in pack only.
        let soc: Int? = dOpt("bms_emsStatus.lcdShowSoc", "ems.lcdShowSoc", "bmsMaster.f32ShowSoc", "bmsMaster.soc",
                             "cmsBattSoc", "pd.soc", "ems.soc", "soc", "bms_bmsStatus.soc").map { Int($0.rounded()) }

        var inW: Double
        let outW: Double
        if isProGen {
            // bmsMaster.inputWatts is what reaches the built-in pack, including the extra battery's
            // transfer, so it reads as input during an outage. pd.* has the device's own port totals.
            inW  = dOpt("pd.wattsInSum") ?? (d("inv.inputWatts") + d("mppt.inWatts"))
            outW = dOpt("pd.wattsOutSum", "inv.outputWatts") ?? 0
        } else if isDelta2 {
            // pd.wattsInSum is the device's own total of every input (AC + solar + car).
            inW  = dOpt("pd.wattsInSum") ?? (d("mppt.inWatts") + d("inv.inputWatts"))
            outW = dOpt("pd.wattsOutSum", "inv.outputWatts", "pd.wattsOut") ?? 0
        } else if isDelta3 {
            inW  = dOpt("bmsMaster.inputWatts", "powInSumW", "wattsInSum", "inputWatts", "inputPower") ?? 0
            outW = dOpt("bmsMaster.outputWatts", "powOutSumW", "wattsOutSum", "outputWatts", "outputPower") ?? 0
        } else {
            inW  = dOpt("pd.wattsInSum") ?? 0
            outW = dOpt("pd.wattsOutSum") ?? 0
        }

        // Wh from BMS mAh × mV
        let mainPrefix = isProGen ? "bmsMaster." : "bms_bmsStatus."
        let vol      = dOpt(mainPrefix + "vol")
        var remainWh = zip2(dOpt(mainPrefix + "remainCap"), vol).map { Int($0 * $1 / 1_000_000) }
        var capWh    = zip2(dOpt(mainPrefix + "designCap"), vol).map { Int($0 * $1 / 1_000_000) }

        // Extra batteries report through the main unit. A pack counts only when it reports a real
        // capacity and voltage, so a missing or zeroed slave leaves the main-only numbers untouched.
        var extras: [BatteryPack] = []
        var extraPrefixes: [String] = []
        for p in slavePrefixes {
            guard let design = dOpt(p + "designCap"), design > 0,
                  let v = dOpt(p + "vol"), v > 0 else { continue }
            let cap  = Int(design * v / 1_000_000)
            let pSoc = dOpt(p + "soc").map { Int($0.rounded()) }
            let rem  = dOpt(p + "remainCap").map { Int($0 * v / 1_000_000) } ?? pSoc.map { cap * $0 / 100 }
            extras.append(BatteryPack(name: "EXTRA", soc: pSoc, remainWh: rem, capacityWh: cap,
                                      soh: dOpt(p + "soh").map { Int($0) }, cycles: dOpt(p + "cycles").map { Int($0) },
                                      tempC: dOpt(p + "temp").map { Int($0.rounded()) }))
            extraPrefixes.append(p)
        }
        var packs: [BatteryPack] = []
        if !extras.isEmpty, let mainRem = remainWh, let mainCap = capWh,
           extras.allSatisfy({ $0.remainWh != nil }) {
            if extras.count > 1 {
                extras = extras.enumerated().map { i, e in
                    BatteryPack(name: "EXTRA \(i + 1)", soc: e.soc, remainWh: e.remainWh, capacityWh: e.capacityWh,
                                soh: e.soh, cycles: e.cycles, tempC: e.tempC)
                }
            }
            let mainSoc = dOpt(mainPrefix + "soc").map { Int($0.rounded()) }
            packs    = [BatteryPack(name: "MAIN", soc: mainSoc, remainWh: mainRem, capacityWh: mainCap,
                                    soh: dOpt(mainPrefix + "soh").map { Int($0) },
                                    cycles: dOpt(mainPrefix + "cycles").map { Int($0) },
                                    tempC: dOpt(mainPrefix + "temp").map { Int($0.rounded()) })] + extras
            remainWh = packs.reduce(0) { $0 + ($1.remainWh ?? 0) }
            capWh    = packs.reduce(0) { $0 + ($1.capacityWh ?? 0) }
        }

        var batteryW: Double? = nil
        if !packs.isEmpty {
            // A discharging DELTA 2 counts what the extra battery feeds it as input: on battery,
            // pd.wattsInSum read 74 W, exactly bms_slave.outputWatts, with AC and solar at 0 W.
            // Read the external ports instead. Each is measured directly, so no pair of messages
            // arriving out of step can fake input during an outage.
            if (isDelta2 && extraPrefixes.contains("bms_slave.")) || isProGen {
                inW = d("inv.inputWatts") + d("mppt.inWatts")
            }
            // Time estimates from the packs' own net power (mA × mV): it covers every pack and the
            // inverter's losses. Port watts stay the fallback if any pack lacks current or voltage.
            let flows = ([mainPrefix] + extraPrefixes).map { p in
                zip2(dOpt(p + "amp"), dOpt(p + "vol")).map { $0.0 * $0.1 / 1_000_000 }
            }
            if !flows.contains(where: { $0 == nil }) { batteryW = flows.reduce(0) { $0 + ($1 ?? 0) } }
        }

        // The DELTA Pro's built-in pack is 80 Ah; the first-gen DELTA Max's is 40 Ah.
        let deviceLabel = isProGen ? (d("bmsMaster.designCap") >= 60_000 ? "DELTA PRO" : "DELTA MAX")
                        : isDelta3 ? "DELTA 3" : isDelta2 ? "DELTA 2" : "ECOFLOW"

        // Limits set in the device's app. The usable floor is the AC cutoff while AC powers something
        // (the inverter shuts off there), otherwise the battery's own discharge floor.
        let limit = dOpt("bms_emsStatus.maxChargeSoc", "ems.maxChargeSoc").map { Int($0) }
        let dsgFloor = dOpt("bms_emsStatus.minDsgSoc", "ems.minDsgSoc").map { Int($0) }
        let acFloor = dOpt("pd.minAcoutSoc").map { Int($0) }
        let acInUse = d("inv.outputWatts") > 0
        var floor = dsgFloor, floorIsAC = false
        if acInUse, let a = acFloor, a > (dsgFloor ?? 0) { floor = a; floorIsAC = true }

        // Faults. Only fields that read 0 on healthy DELTA 2 and DELTA Pro units count: the BMS
        // errCode / allErrCode fields carry non-zero values in normal operation, so they're ignored.
        var faults: [(name: String, code: Int)] = []
        func fault(_ key: String, _ name: String) {
            if let c = dOpt(key).map({ Int($0) }), c != 0 { faults.append((name, c)) }
        }
        fault("pd.errCode", "System fault")
        fault("inv.errCode", "Inverter fault")
        fault("mppt.faultCode", "Solar/DC fault")
        fault(mainPrefix + "bmsFault", extraPrefixes.isEmpty ? "Battery fault" : "Main battery fault")
        for (i, p) in extraPrefixes.enumerated() {
            fault(p + "bmsFault", extraPrefixes.count > 1 ? "Extra battery \(i + 1) fault" : "Extra battery fault")
        }

        return EFStatus(inW: inW, outW: outW, soc: soc,
                        remainWh: remainWh, capacityWh: capWh, deviceLabel: deviceLabel,
                        packs: packs, batteryW: batteryW,
                        gridV: dOpt("inv.acInVol").map { $0 / 1000 },
                        chargeLimit: limit.flatMap { (1..<100).contains($0) ? $0 : nil },
                        dischargeFloor: floor.flatMap { (1..<100).contains($0) ? $0 : nil },
                        floorIsAC: floorIsAC,
                        soh: dOpt(mainPrefix + "soh").flatMap { (1...100).contains(Int($0)) ? Int($0) : nil },
                        cycles: dOpt(mainPrefix + "cycles").map { Int($0) },
                        tempC: dOpt(mainPrefix + "temp").map { Int($0.rounded()) },
                        faults: faults)
    }

    private static func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? {
        guard let a, let b else { return nil }
        return (a, b)
    }

    // MARK: – Transport

    private func ecoflowJSON(method: String, path: String,
                             query: [String: String] = [:], body: [String: Any]? = nil) async throws -> [String: Any] {
        let req = try signedRequest(method: method, path: path, query: query, body: body)
        let (data, response) = try await Self.session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let apiMsg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw ecoError(code: http.statusCode, message: apiMsg ?? "EcoFlow HTTP \(http.statusCode)")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ecoError(code: 1, message: "Invalid EcoFlow response")
        }
        return json
    }

    private func requireOK(_ json: [String: Any]) throws {
        let ok: Bool
        if let s = json["code"] as? String {
            ok = s == "0"
        } else if let n = json["code"] as? NSNumber {
            ok = n.intValue == 0
        } else {
            ok = false
        }
        guard ok else {
            throw ecoError(code: 1, message: (json["message"] as? String) ?? "API error")
        }
    }

    private func ecoError(code: Int, message: String) -> NSError {
        NSError(domain: "EcoFlow", code: code,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let s = raw as? String { return Int(s) }
        if let n = raw as? NSNumber { return n.intValue }
        return nil
    }

    // MARK: – Signing

    // EcoFlow signs "k=v&…" of every query/body parameter (flattened, ASCII-sorted),
    // followed by accessKey, nonce and timestamp. Requests that omit them are rejected.
    private func signedRequest(method: String, path: String,
                               query: [String: String], body: [String: Any]?) throws -> URLRequest {
        var comps = URLComponents(string: "https://api.ecoflow.com\(path)")
        if !query.isEmpty {
            comps?.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        }
        guard let url = comps?.url else { throw URLError(.badURL) }

        var pairs = query.map { ($0.key, $0.value) }
        if let body { Self.flatten(body, prefix: "", into: &pairs) }
        let params = pairs.sorted { $0.0 < $1.0 }.map { "\($0.0)=\($0.1)" }

        let nonce     = String(Int.random(in: 100_000...999_999))
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let raw = (params + ["accessKey=\(accessKey)", "nonce=\(nonce)", "timestamp=\(timestamp)"])
            .joined(separator: "&")

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = method
        req.setValue(accessKey, forHTTPHeaderField: "accessKey")
        req.setValue(nonce,     forHTTPHeaderField: "nonce")
        req.setValue(timestamp, forHTTPHeaderField: "timestamp")
        req.setValue(hmac(key: secretKey, data: raw), forHTTPHeaderField: "sign")
        if let body {
            req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private static func flatten(_ value: Any, prefix: String, into out: inout [(String, String)]) {
        switch value {
        case let dict as [String: Any]:
            for (k, v) in dict { flatten(v, prefix: prefix.isEmpty ? k : "\(prefix).\(k)", into: &out) }
        case let arr as [Any]:
            for (i, v) in arr.enumerated() { flatten(v, prefix: "\(prefix)[\(i)]", into: &out) }
        default:
            out.append((prefix, "\(value)"))
        }
    }

    private func hmac(key: String, data: String) -> String {
        let symKey = SymmetricKey(data: Data(key.utf8))
        let mac    = HMAC<SHA256>.authenticationCode(for: Data(data.utf8), using: symKey)
        return Data(mac).map { String(format: "%02x", $0) }.joined()
    }
}
