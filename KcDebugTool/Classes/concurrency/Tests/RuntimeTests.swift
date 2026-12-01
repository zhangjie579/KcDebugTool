import Foundation

func uncancellablePause() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { continuation.resume() }
    }
}

@main enum RuntimeTests {
    static func main() async throws {
        let initial = KcConcurrencyMonitor.report()
        precondition(initial["status"] as? String == "recording", "DEBUG autostart did not install runtime hooks: \(initial)")
        KcConcurrencyMonitor.reset()
        let cancelled = Task.detached {
            for _ in 0..<5 { await uncancellablePause(); await Task.yield() }
        }
        cancelled.cancel()
        await withTaskGroup(of: Int.self) { group in
            for i in 0..<160 {
                group.addTask {
                    await Task.yield()
                    await MainActor.run { _ = i + 1 }
                    return i
                }
            }
            var sum = 0
            for await value in group { sum += value }
            precondition(sum == (0..<160).reduce(0, +), "hook changed task results")
        }
        async let child: Void = uncancellablePause()
        _ = await child
        try await Task.sleep(nanoseconds: 10_000_000)
        try await Task.sleep(for: .milliseconds(10))
        await cancelled.value
        let report = KcConcurrencyMonitor.report()
        let events = report["events"] as! [[String: Any]]
        let tasks = report["tasks"] as! [[String: Any]]
        precondition(events.count > 100 && !tasks.isEmpty)
        let observedExecutors = Dictionary(grouping: events, by: { $0["executor"] as! String }).mapValues(\.count)
        print("Observed runtime paths:", observedExecutors)
        // Darwin's standard MainActor may bypass both legacy hooks and rebinding.
        // Running MainActor work is tested above; do not assert nonexistent coverage.
        precondition(events.contains { $0["executor"] as? String == "global" })
        precondition(events.contains { $0["cancelledAtEnqueue"] as? Bool == true })
        let findings = report["findings"] as! [[String: Any]]
        precondition(findings.contains { $0["kind"] as? String == "schedulingAfterCancellation" })
        // Exercise all four installed hook ABIs against the live current task with
        // non-consuming originals, independent of OS paths that bypass legacy hooks.
        precondition(KCTestHookForwarding())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try KcConcurrencyMonitor.export(to: url)
        let exported = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        precondition(exported["schemaVersion"] as? Int == 1)
        KcConcurrencyMonitor.stop()
        KcConcurrencyMonitor.reset()
        await Task.detached { await Task.yield() }.value
        let stopped = KcConcurrencyMonitor.report()
        precondition((stopped["events"] as! [Any]).isEmpty, "stop still records")
        precondition(KcConcurrencyMonitor.start())
        await Task.detached { await Task.yield() }.value
        precondition(!(KcConcurrencyMonitor.report()["events"] as! [Any]).isEmpty)
        KcConcurrencyMonitor.reset()
        await Task.detached {
            for _ in 0..<4500 { await Task.yield() }
        }.value
        let bounded = KcConcurrencyMonitor.report()
        precondition((bounded["events"] as! [Any]).count == 4096)
        precondition((bounded["overwrittenEvents"] as! NSNumber).intValue > 0)
        print("PASS automatic global capture/cancellation findings; detached/group/async-let/MainActor/sleep results; four hook ABI forwarding checks; JSON; stop/restart (\(events.count) events, \(tasks.count) tasks)")
    }
}
