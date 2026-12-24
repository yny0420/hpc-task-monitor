import Foundation

@main struct ResourceAccountingTests {
    static func main() throws {
        let rates = try JSONDecoder().decode(GPUPriceBook.self, from: Data(#"{"currency":"EUR","partitions":{"gpu-fast":{"kind":"gpu","rate_per_gpu_hour":3},"gpu-standard":{"kind":"gpu","rate_per_gpu_hour":2}}}"#.utf8))
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) { if !condition() { fatalError(message) } }
        expect(ResourceAccounting.gpuCount("cpu=8,gres/gpu=2,gres/gpu:a100=2") == 2, "generic GPU total not double counted")
        expect(ResourceAccounting.gpuCount("gres/gpu:a100=1,gres/gpu:v100=2") == 3, "typed GPUs summed")
        expect(ResourceAccounting.gpuCount("gres:gpu:a40:2") == 2, "live requested GRES")
        expect(ResourceAccounting.elapsedSeconds("2-03:04:05") == 183845, "Slurm days parsed")
        expect(ResourceAccounting.elapsedSeconds("2:30") == 150, "squeue mm:ss parsed")
        let rows = [
            ["job_id":"100_1","partition":"gpu-fast","state":"COMPLETED","alloc_tres":"gres/gpu=2,gres/gpu:a100=2","req_tres":"gres/gpu=3","elapsed_raw":"3600","source":"sacct"],
            ["job_id":"100_2","partition":"gpu-fast","state":"FAILED","alloc_tres":"gres/gpu=1","elapsed_raw":"1800","source":"sacct"],
            ["job_id":"100_3","partition":"gpu-fast","state":"RUNNING","req_tres":"gres/gpu=1","elapsed":"00:30:00","elapsed_raw":"600","source":"squeue","nodes":"1"],
            ["job_id":"100_[4-10]","partition":"gpu-fast","state":"PENDING","req_tres":"gres/gpu=1","elapsed":"00:00:00","source":"squeue"],
            ["job_id":"100_1.batch","partition":"gpu-fast","state":"COMPLETED","alloc_tres":"gres/gpu=2","elapsed_raw":"3600","source":"sacct"],
            ["job_id":"100_4","partition":"gpu-fast","state":"CANCELLED","elapsed_raw":"0","source":"sacct"],
            ["job_id":"100_5","partition":"new-gpu","state":"COMPLETED","alloc_tres":"gres/gpu=1","elapsed_raw":"7200","source":"sacct"],
            ["job_id":"100_6","partition":"gpu-standard","state":"RUNNING","gres":"gpu:1","nodes":"2","elapsed":"00:30:00","source":"squeue"]
        ]
        let parent = ["job_id":"100","partition":"gpu-fast","state":"COMPLETED","alloc_tres":"gres/gpu=100","elapsed_raw":"3600","source":"sacct"]
        let est = ResourceAccounting.estimate(records: rows + [parent, rows[0]], rates: rates)
        expect(est.currency == "EUR", "currency travels with estimate")
        expect(est.gpuHours == 5, "five card-hours, including unpriced GPU")
        expect(est.knownCost == 9, "known allocation + failure + current elapsed request fallback")
        expect(est.unpricedHours == 2 && est.unknownMembers == 1 && est.incomplete, "unknown not guessed")
        expect(est.estimatedFromRequest == 1, "fallback recorded")
        let fs = ResourceAccounting.parseFilesystems("Filesystem 1024-blocks Used Available Capacity Mounted on\nserver:/home 10000 2500 7500 25% /home\nserver:/s 100000 82000 18000 82% /storage\n")
        expect(fs.count == 2 && fs[1].usedPercent == 82, "df parsed")
        let quota = ResourceAccounting.parseQuota("Disk quotas for grp example:\n Filesystem kbytes quota limit grace files quota limit grace\n /storage 1024 2048 4096 - 32 0 0 -\n", scope:"Group")!
        expect(quota.percentOfLimit == 25 && quota.files == 32, "group quota parsed")
        let personal = ResourceAccounting.parseQuota(" /storage 1024 0 0 - 32 0 0 -", scope:"Personal")!
        expect(personal.hardKiB == nil && personal.percentOfLimit == nil, "zero limit not zero usage")
        expect(ResourceAccounting.parseQuota("lfs unavailable", scope:"Personal") == nil, "unavailable stays unknown")
        print("ResourceAccounting tests PASS")
    }
}
