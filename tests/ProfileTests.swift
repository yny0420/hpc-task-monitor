import Foundation
import AppKit

@main struct ProfileTests {
    @MainActor static func main() throws {
        func expect(_ condition: @autoclosure () -> Bool, _ reason: String) { if !condition() { fatalError(reason) } }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "HPCMonitorTests." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacyData = Data(#"{"host":"alpha.example.org","port":"","sshUser":"researcher","slurmUser":"researcher","historyDays":24}"#.utf8)
        let old = try JSONDecoder().decode(ConnectionSettings.self, from: legacyData)
        expect(old.isComplete && old.paths.isEmpty && old.quotaMount == nil, "legacy config decodes safely")
        preferences.set(legacyData, forKey: "connectionSettings.v2")
        let originalRates = Data(#"{"currency":"EUR","partitions":{"gpu-example":{"kind":"gpu","rate_per_gpu_hour":1.5}}}"#.utf8)
        try originalRates.write(to: directory.appendingPathComponent("cluster_rates.json"))
        let store = MonitorStore(root: directory, defaults: preferences)
        expect(store.settings == old, "legacy connection retained")
        expect(store.profiles.count == 1, "legacy connection registered")
        let originalPath = store.profileURL
        let migrated = try Data(contentsOf: store.ratesURL)
        expect(migrated == originalRates, "legacy prices retained only for original profile")
        var second = old
        second.host = "beta.example.org"
        second.account = "lab2"
        second.storagePaths = "/scratch\n/shared/project with spaces"
        second.quotaMount = "/scratch"
        expect(second.isComplete, "custom remote paths accepted")
        expect(store.saveSettings(second), "switch cluster")
        expect(store.profileURL != originalPath, "data paths isolated")
        let (book, _) = GPUPriceBook.load(store.ratesURL)
        expect(book?.partitions.isEmpty == true, "new cluster has no imported prices")
        expect(store.jobs.isEmpty && store.resources == nil, "no stale job snapshot")
        expect(store.saveSettings(old), "restore original cluster")
        expect(store.profileURL == originalPath, "old profile restored")
        let after = try Data(contentsOf: store.ratesURL)
        expect(after == originalRates, "original rates intact")
        let reopened = MonitorStore(root: directory, defaults: preferences)
        expect(reopened.profiles.count == 2 && reopened.settings.identity == old.identity, "persist both profiles")
        var invalid = old
        invalid.host = "-oProxyCommand=bad"
        expect(!invalid.isComplete, "reject option injection")
        invalid = old; invalid.storagePaths = "relative"
        expect(!invalid.isComplete, "reject relative remote paths")
        invalid = old; invalid.account = "lab;echo hi"
        expect(!invalid.isComplete, "reject invalid account")
        var third = old; third.account = "different"
        expect(third.identity != old.identity, "account has isolated identity")
        let pristine = ConnectionSettings()
        expect(!pristine.isComplete && pristine.registryURL == nil, "fresh install requires setup")
        let testSettings = second
        let response = """
        __HPC_MONITOR_SQUEUE__
        __HPC_MONITOR_SACCT__
        123|123|synthetic|researcher|100|COMPLETED|0:0|01:00:00|02:00:00|gpu-example|normal|2026-01-01|2026-01-01|2026-01-01|1|4|4|8G|node1|/scratch|cpu=4,gres/gpu=2|cpu=4,gres/gpu=2|3600
        __HPC_MONITOR_DF__
        Filesystem 1024-blocks Used Available Capacity Mounted on
        fake:/scratch 10000 2500 7500 25% /scratch
        __HPC_MONITOR_USER_QUOTA__
        /scratch 1024 2048 4096 - 32 0 0 -
        __HPC_MONITOR_GROUP_QUOTA__
        /scratch 2048 4096 8192 - 64 0 0 -
        __HPC_MONITOR_TIME__
        2026-01-01 00:00:00 UTC
        """
        let syntheticRates = directory.appendingPathComponent("synthetic-rates.json")
        try originalRates.write(to: syntheticRates)
        let snapshot = try SlurmBackend.fetch(settings: testSettings, metadataURL: store.metadataURL, registryURL: nil, ratesURL: syntheticRates, sshRunner: { config, command in
            expect(config == testSettings, "selected profile controls SSH")
            expect(command.contains("-A 'lab2'"), "account filter propagated")
            expect(command.contains("'/shared/project with spaces'"), "remote path safely quoted")
            expect(command.contains("lfs quota -u 'researcher' '/scratch'"), "quota scope propagated")
            expect(!command.contains("sbatch") && !command.contains("scancel"), "read-only query")
            return response
        })
        expect(snapshot.jobs.count == 1, "scheduler record parsed")
        expect(snapshot.jobs[0].gpuCost?.knownCost == 3 && snapshot.jobs[0].gpuCost?.currency == "EUR", "profile price estimate")
        expect(snapshot.resources?.quotas.count == 2 && snapshot.resources?.filesystems.count == 1, "storage parsed")
        print("Profile and mocked SSH integration tests PASS")
    }
}
