import Foundation

// An editable, per-profile rate book; no institution-specific rates are bundled.
struct GPUPriceBook: Codable {
    struct Rate: Codable {
        let kind: String
        let rate_per_gpu_hour: Double?
        let gpu_model: String?
    }
    let currency: String
    let partitions: [String: Rate]

    var isValid: Bool {
        currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil &&
        partitions.allSatisfy { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ["gpu", "cpu"].contains($0.value.kind) && ($0.value.rate_per_gpu_hour.map { $0.isFinite && $0 >= 0 } ?? true) }
    }

    static func load(_ url: URL) -> (GPUPriceBook?, String?) {
        do {
            let book = try JSONDecoder().decode(GPUPriceBook.self, from: Data(contentsOf: url))
            guard book.isValid else {
                return (nil, "Rates file is invalid (expected a 3-letter currency code, gpu/cpu kinds and nonnegative finite rates).")
            }
            return (book, book.partitions.values.contains(where: { $0.kind == "gpu" && $0.rate_per_gpu_hour != nil }) ? nil : "No GPU prices configured. GPU-hours remain available; add rates for estimates.")
        } catch { return (nil, "Rates file unavailable or invalid: \(error.localizedDescription)") }
    }
}

struct GPUCostLine: Codable, Hashable, Identifiable {
    var id: String { partition }
    let partition: String
    let gpuHours: Double
    let estimatedCNY: Double
    let unpricedHours: Double
    let unknownMembers: Int
    let estimatedFromRequest: Int
    let rate: Double?
    let members: Int
}

struct GPUCostEstimate: Codable, Hashable {
    let lines: [GPUCostLine]
    var currency: String? = nil
    var gpuHours: Double { lines.reduce(0) { $0 + $1.gpuHours } }
    var knownCost: Double { lines.reduce(0) { $0 + $1.estimatedCNY } }
    var unpricedHours: Double { lines.reduce(0) { $0 + $1.unpricedHours } }
    var unknownMembers: Int { lines.reduce(0) { $0 + $1.unknownMembers } }
    var estimatedFromRequest: Int { lines.reduce(0) { $0 + $1.estimatedFromRequest } }
    var hasGPU: Bool { !lines.isEmpty }
    var incomplete: Bool { unpricedHours > 0 || unknownMembers > 0 }
    var costText: String { !hasGPU ? "—" : (currency.map { "\($0) " } ?? "") + String(format: "%.2f%@", knownCost, incomplete ? " + unknown" : "") }
}

struct StorageFilesystem: Codable, Hashable, Identifiable {
    var id: String { mount }
    let mount: String
    let totalKiB: Double
    let usedKiB: Double
    let availableKiB: Double
    let usedPercent: Double
}

struct StorageQuota: Codable, Hashable, Identifiable {
    var id: String { scope }
    let scope: String
    let filesystem: String
    let usedKiB: Double
    let softKiB: Double?
    let hardKiB: Double?
    let files: Int64?
    var percentOfLimit: Double? {
        guard let limit = hardKiB ?? softKiB, limit > 0 else { return nil }
        return usedKiB / limit * 100
    }
}

struct ClusterResourceSnapshot: Codable {
    let filesystems: [StorageFilesystem]
    let quotas: [StorageQuota]
    let storageNotes: [String]
    let rateNote: String
    let rateError: String?
    var metadataNote: String? = nil
    var currency: String? = nil
}

enum ResourceAccounting {
    static func gpuCount(_ value: String?) -> Int? {
        guard let value else { return nil }
        // Generic total takes precedence over typed parts (which often repeat it).
        let items = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        var generic: Int?; var typed: [Int] = []
        for item in items {
            let clean = item.split(separator: "(", maxSplits: 1).first.map(String.init) ?? item
            let parts = clean.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, let n = Int(parts[1]), n >= 0 {
                if parts[0] == "gres/gpu" || parts[0] == "gpu" { generic = n }
                else if parts[0].hasPrefix("gres/gpu:") || parts[0].hasPrefix("gres/gpu/") { typed.append(n) }
                continue
            }
            let fields = clean.split(separator: ":").map(String.init)
            guard let n = fields.last.flatMap(Int.init), n >= 0 else { continue }
            if fields.first == "gpu" || (fields.count >= 3 && fields[0] == "gres" && fields[1] == "gpu") {
                let base = fields.first == "gpu" ? 2 : 3
                if fields.count == base { generic = n } else { typed.append(n) }
            }
        }
        return generic ?? (typed.isEmpty ? nil : typed.reduce(0,+))
    }

    static func elapsedSeconds(_ value: String?) -> Double? {
        guard let value, !value.isEmpty else { return nil }
        let dayParts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard dayParts.count <= 2 else { return nil }
        let days = dayParts.count == 2 ? Double(dayParts[0]) : 0
        guard let days, days >= 0 else { return nil }
        let parts = dayParts.last!.split(separator: ":", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Double($0) }
        guard numbers.count == parts.count, (2...3).contains(numbers.count), numbers.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        let seconds = numbers.reversed().enumerated().reduce(0.0) { $0 + $1.element * pow(60.0, Double($1.offset)) }
        return days * 86400 + seconds
    }

    static func estimate(records: [[String: String]], rates: GPUPriceBook?) -> GPUCostEstimate {
        var lines: [String: GPUCostLine] = [:]
        // A plain parent record (if present) alongside explicit array tasks is a group summary.
        let arrayParents = Set(records.compactMap { record -> String? in
            guard let id = record["job_id"], let i = id.firstIndex(of: "_"), !id.contains(".") else { return nil }
            return String(id[..<i])
        })
        var seen: Set<String> = []
        for record in records {
            let id = record["job_id"] ?? ""
            guard !id.isEmpty, !id.contains("."), !arrayParents.contains(id), seen.insert(id).inserted else { continue }
            let partition = record["partition"] ?? "Unknown"
            let rate = rates?.partitions[partition]
            let allocation = gpuCount(record["alloc_tres"])
            let request = gpuCount(record["req_tres"])
            // squeue GRES is per node; only infer a total for a one-node job.
            let queueGPU = record["nodes"] == "1" ? gpuCount(record["gres"]) : nil
            let hasGPU = rate?.kind == "gpu" || (allocation ?? 0) > 0 || (request ?? 0) > 0 || (gpuCount(record["gres"]) ?? 0) > 0
            guard hasGPU else { continue }
            let state = record["state"] ?? "UNKNOWN"
            // Compact pending array ranges are not allocations; pending has incurred no charge.
            guard state != "PENDING", !id.contains("[") else { continue }
            let elapsed: Double? = record["source"] == "squeue" ? elapsedSeconds(record["elapsed"]) : (record["elapsed_raw"].flatMap(Double.init) ?? elapsedSeconds(record["elapsed"]))
            let gpu = allocation ?? request ?? queueGPU
            let price = rate?.kind == "gpu" ? rate?.rate_per_gpu_hour : nil
            let previous = lines[partition] ?? GPUCostLine(partition: partition, gpuHours: 0, estimatedCNY: 0, unpricedHours: 0, unknownMembers: 0, estimatedFromRequest: 0, rate: price, members: 0)
            let validElapsed = elapsed.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            let hours: Double?
            if validElapsed == 0 { hours = 0 }
            else if let gpu, let validElapsed { hours = Double(gpu) * validElapsed / 3600 }
            else { hours = nil }
            let h = hours ?? 0
            lines[partition] = GPUCostLine(partition: partition, gpuHours: previous.gpuHours + h, estimatedCNY: previous.estimatedCNY + h * (price ?? 0), unpricedHours: previous.unpricedHours + (price == nil ? h : 0), unknownMembers: previous.unknownMembers + (hours == nil ? 1 : 0), estimatedFromRequest: previous.estimatedFromRequest + (hours != nil && h > 0 && allocation == nil ? 1 : 0), rate: price, members: previous.members + 1)
        }
        return GPUCostEstimate(lines: lines.values.sorted { $0.partition < $1.partition }, currency: rates?.currency)
    }

    static func parseFilesystems(_ text: String) -> [StorageFilesystem] {
        var result: [StorageFilesystem] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard f.count >= 6, let total = Double(f[f.count-5]), total > 0,
                  let used = Double(f[f.count-4]), let avail = Double(f[f.count-3]),
                  let percent = Double(f[f.count-2].replacingOccurrences(of: "%", with: "")) else { continue }
            let mount = f.last!
            if !result.contains(where: { $0.mount == mount }) { result.append(StorageFilesystem(mount: mount,totalKiB: total,usedKiB: used,availableKiB: avail,usedPercent: percent)) }
        }
        return result
    }

    static func parseQuota(_ text: String, scope: String) -> StorageQuota? {
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "*")) }
            // Lustre quota output with fixed -k units: fs, kbytes, soft, hard, grace, files, ...
            guard f.count >= 6, f[0].hasPrefix("/"), let used = Double(f[1]), let soft = Double(f[2]), let hard = Double(f[3]), used >= 0 else { continue }
            return StorageQuota(scope: scope,filesystem: f[0],usedKiB: used,softKiB: soft > 0 ? soft : nil,hardKiB: hard > 0 ? hard : nil,files: Int64(f[5]))
        }
        return nil
    }
}
