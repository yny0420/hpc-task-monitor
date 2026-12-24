import SwiftUI
import AppKit

struct ResourceDashboardView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: MonitorStore
    @State private var tab = 0
    @State private var search = ""
    @State private var showRateEditor = false
    private var gpuJobs: [Job] {
        store.jobs.filter { $0.gpuCost?.hasGPU == true }.sorted { ($0.gpuCost?.knownCost ?? 0) > ($1.gpuCost?.knownCost ?? 0) }
    }
    private var sums: [GPUCostLine] {
        let all: [GPUCostLine] = gpuJobs.flatMap { $0.gpuCost?.lines ?? [] }
        let groups = Dictionary(grouping: all, by: \.partition)
        var result: [GPUCostLine] = []
        for (partition, rows) in groups {
            let hours = rows.reduce(0.0) { $0 + $1.gpuHours }
            let cost = rows.reduce(0.0) { $0 + $1.estimatedCNY }
            let unpriced = rows.reduce(0.0) { $0 + $1.unpricedHours }
            let unknown = rows.reduce(0) { $0 + $1.unknownMembers }
            let fallback = rows.reduce(0) { $0 + $1.estimatedFromRequest }
            let members = rows.reduce(0) { $0 + $1.members }
            result.append(GPUCostLine(partition: partition, gpuHours: hours, estimatedCNY: cost, unpricedHours: unpriced, unknownMembers: unknown, estimatedFromRequest: fallback, rate: rows.first?.rate, members: members))
        }
        return result.sorted { $0.estimatedCNY > $1.estimatedCNY }
    }
    private var hours: Double { sums.reduce(0) { $0 + $1.gpuHours } }
    private var amount: Double { sums.reduce(0) { $0 + $1.estimatedCNY } }
    private var unpriced: Double { sums.reduce(0) { $0 + $1.unpricedHours } }
    private var unknown: Int { sums.reduce(0) { $0 + $1.unknownMembers } }
    private var incomplete: Bool { unpriced > 0 || unknown > 0 }
    private func money(_ amount: Double) -> String { (store.resources?.currency.map { "\($0) " } ?? "") + String(format: "%.2f", amount) }
    private func hrs(_ hours: Double) -> String { String(format: "%.2f", hours) }
    private func capacity(_ kib: Double) -> String {
        let gib = kib / 1_048_576
        if gib >= 1024 { return String(format: "%.2f TiB", gib / 1024) }
        if gib >= 1 { return String(format: "%.2f GiB", gib) }
        return String(format: "%.1f MiB", kib / 1024)
    }
    private func card(_ title: String, _ value: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1)
            Text(subtitle).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
    }
    private func storageBar(_ pct: Double) -> some View {
        ProgressView(value: min(max(pct, 0), 100), total: 100).tint(pct >= 90 ? .red : (pct >= 80 ? .orange : .blue))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Cluster Resources", systemImage: "chart.bar.xaxis").font(.title2.weight(.semibold))
                Spacer()
                if store.isRefreshing { ProgressView().controlSize(.small) }
                Button("Edit Rates", systemImage: "slider.horizontal.3") { showRateEditor = true }.disabled(store.isRefreshing || !store.hasValidSettings)
                Button("Refresh", systemImage: "arrow.clockwise") { store.refresh() }.disabled(store.isRefreshing || !store.hasValidSettings)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Text("Cluster snapshot: \(store.fetchedAt)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Resource view", selection: $tab) { Text("GPU Costs").tag(0); Text("Storage & Quota").tag(1) }.pickerStyle(.segmented).labelsHidden().frame(width: 330)
            }
            if let error = store.errorMessage { Text("Last refresh failed: \(error)").font(.caption).foregroundStyle(.orange).lineLimit(2) }
            Divider()
            if store.resources == nil {
                ContentUnavailableView("Refresh Required", systemImage: "arrow.clockwise", description: Text("Refresh the cluster to load the new accounting and quota information; older snapshots do not contain these fields."))
            } else if tab == 0 { gpuView } else { storageView }
        }.padding(22).frame(minWidth: 920, idealWidth: 1000, minHeight: 650, idealHeight: 730)
        .sheet(isPresented: $showRateEditor) { RateEditorView(store: store) }
    }
    private var gpuView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                card("Estimated GPU fees", money(amount) + (incomplete ? "+" : ""), incomplete ? "Partial estimate" : "Known configured rates")
                card("GPU card-hours", hrs(hours), "All allocation members in returned history")
                card("GPU job groups", "\(gpuJobs.count)", "Array members counted separately in fee")
            }
            Text("History: \(store.days) days. Full elapsed time of jobs returned by squeue/sacct, including fees for failed or cancelled jobs that actually ran. Not a calendar-period invoice; CPU/storage fees excluded.").font(.caption).foregroundStyle(.secondary)
            if let resources = store.resources {
                Text(resources.rateNote).font(.caption).foregroundStyle(.secondary)
                if let error = resources.rateError { Text(error).font(.caption).foregroundStyle(.orange) }
            }
            if incomplete { Text("Unknown amount excluded: \(hrs(unpriced)) unpriced GPU-hours; \(unknown) allocation member(s) lack duration/count.").font(.caption).foregroundStyle(.orange) }
            HStack { Text("By GPU partition").font(.headline); Spacer(); Button("Open JSON", systemImage: "doc.text") { NSWorkspace.shared.open(store.ratesURL) } }
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                    GridRow { Text("Partition"); Text("Rate / card·h"); Text("GPU·h"); Text("Estimated fee"); Text("Unknown") }.font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Divider()
                    ForEach(sums) { line in
                        GridRow {
                            Text(line.partition).font(.callout)
                            Text(line.rate.map { String(format: "%.2f", $0) } ?? "Unknown").monospacedDigit()
                            Text(hrs(line.gpuHours)).monospacedDigit()
                            Text(money(line.estimatedCNY) + (line.unpricedHours > 0 || line.unknownMembers > 0 ? "+" : "")).monospacedDigit()
                            Text(line.unknownMembers == 0 && line.unpricedHours == 0 ? "—" : "\(line.unknownMembers) / \(hrs(line.unpricedHours))h").foregroundStyle(.orange)
                        }.font(.callout)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }.frame(maxHeight: 170)
            Divider()
            HStack { Text("Individual job groups").font(.headline); Spacer(); TextField("Filter job name or ID", text: $search).frame(width: 230) }
            Table(gpuJobs.filter { search.isEmpty || $0.jobName.localizedCaseInsensitiveContains(search) || $0.jobID.contains(search) }) {
                TableColumn("JobID", value: \.jobID).width(min: 90, ideal: 100)
                TableColumn("Job Name", value: \.jobName).width(min: 130, ideal: 220)
                TableColumn("Partition", value: \.partition).width(min: 100, ideal: 120)
                TableColumn("GPU·h") { job in Text(hrs(job.gpuCost?.gpuHours ?? 0)).monospacedDigit() }.width(min: 75, ideal: 85)
                TableColumn("Estimated fee") { job in Text(job.gpuCost?.costText ?? "—").monospacedDigit() }.width(min: 100, ideal: 125)
                TableColumn("Status", value: \.displayStatus).width(min: 80, ideal: 100)
            }.frame(minHeight: 175)
        }
    }
    private var storageView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Lustre user and group quotas (optional)").font(.headline)
                Text("Reported usage is from Lustre quotas, not a recursive directory scan. Personal and group quota usage can overlap; do not add them together. Zero quota limit means no explicit limit is reported, not an empty disk.").font(.caption).foregroundStyle(.secondary)
                ForEach(store.resources?.quotas ?? []) { q in
                    GroupBox(q.scope) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Text(capacity(q.usedKiB)).font(.title2.weight(.semibold)).monospacedDigit(); Spacer(); if let pct = q.percentOfLimit { Text(String(format: "%.1f%% of limit", pct)).monospacedDigit() } }
                            if let pct = q.percentOfLimit { storageBar(pct) }
                            if let limit = q.hardKiB ?? q.softKiB { Text("Quota remaining: \(capacity(max(0, limit - q.usedKiB)))").font(.callout).foregroundStyle(.secondary) }
                            HStack { Text("Soft limit: \(q.softKiB.map(capacity) ?? "Not reported")"); Spacer(); Text("Hard limit: \(q.hardKiB.map(capacity) ?? "Not reported")") }.font(.callout).foregroundStyle(.secondary)
                            if let n = q.files { Text("Files: \(n.formatted()) · \(q.filesystem)").font(.caption).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                    }
                }
                Divider()
                Text("Shared filesystem capacity").font(.headline)
                Text("These figures describe the entire mounted filesystem, not your personal or group allocation.").font(.caption).foregroundStyle(.secondary)
                ForEach(store.resources?.filesystems ?? []) { fs in
                    GroupBox(fs.mount) {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack { Text(String(format: "%.0f%% used", fs.usedPercent)).font(.title3.weight(.semibold)); Spacer(); Text("Available: \(capacity(fs.availableKiB))").foregroundStyle(.secondary) }
                            storageBar(fs.usedPercent)
                            HStack { Text("Total: \(capacity(fs.totalKiB))"); Spacer(); Text("Used: \(capacity(fs.usedKiB))") }.font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
                    }
                }
                ForEach(store.resources?.storageNotes ?? [], id: \.self) { note in Text(note).font(.caption).foregroundStyle(.orange) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 2)
        }
    }
}

struct RateEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: MonitorStore
    @State private var source = ""
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("GPU Rate Table").font(.title2.weight(.semibold))
            Text("Rates apply only to \(store.settings.displayName). Set the currency code and exact Slurm partition names. Prices are per allocated GPU-hour. No rate is guessed.").foregroundStyle(.secondary)
            Text("Example (illustrative only): { \"currency\": \"USD\", \"partitions\": { \"gpu-example\": { \"kind\": \"gpu\", \"rate_per_gpu_hour\": 1.5 } } }").font(.caption.monospaced()).textSelection(.enabled)
            TextEditor(text: $source).font(.system(.body, design: .monospaced)).frame(minHeight: 270).border(.quaternary)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save & Refresh") {
                    do {
                        let data = Data(source.utf8)
                        let book = try JSONDecoder().decode(GPUPriceBook.self, from: data)
                        guard book.isValid else { error = "Invalid currency, partition type or price."; return }
                        try data.write(to: store.ratesURL, options: .atomic)
                        dismiss()
                        store.refresh()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(store.isRefreshing)
            }
        }.padding(24).frame(width: 650).onAppear {
            do { source = try String(contentsOf: store.ratesURL, encoding: .utf8) }
            catch { source = "{\"currency\":\"USD\",\"partitions\":{}}"; self.error = error.localizedDescription }
        }
    }
}
