import Foundation

@objc(MGSnapshotFixture) final class MGSnapshotFixture: NSObject {}

@main enum SnapshotTests {
    static func main() throws {
        let session = UUID()
        func snapshot(_ objects: [KcMemorySnapshot.Object], filter: [String] = ["Fixture"]) -> KcMemorySnapshot {
            .init(processSession: session, label: "test", classPrefixes: filter, objects: objects)
        }
        let a = KcMemorySnapshot.Object(address: 16, className: "Fixture.A", size: 32)
        let b = KcMemorySnapshot.Object(address: 32, className: "Fixture.A", size: 32)
        let c = KcMemorySnapshot.Object(address: 48, className: "Fixture.A", size: 32)
        let baseline = snapshot([a]), second = snapshot([a, b]), third = snapshot([a, b, c])
        let diff = try baseline.compare(to: third)
        precondition(diff.classes[0].countDelta == 2 && diff.classes[0].bytesDelta == 64)
        precondition(diff.classes[0].added == [b, c] && diff.classes[0].matchingAddressCount == 1)
        let removed = try third.compare(to: baseline)
        precondition(removed.classes[0].removed == [b, c])
        let growing = try KcMemoryGrowth.growingClasses(in: [baseline, second, third])
        precondition(growing == ["Fixture.A"])
        let plateau = try KcMemoryGrowth.growingClasses(in: [baseline, third, third])
        precondition(plateau.isEmpty)
        // An address reused for another class/size must appear as removed + added.
        let reused = snapshot([.init(address: 16, className: "Fixture.B", size: 64)])
        let reuseDiff = try baseline.compare(to: reused)
        precondition(reuseDiff.classes.allSatisfy { $0.matchingAddressCount == 0 })
        do { _ = try baseline.compare(to: snapshot([], filter: [])); fatalError("filter mismatch accepted") }
        catch KcMemorySnapshot.ComparisonError.differentFilter {}
        let foreign = KcMemorySnapshot(processSession: UUID(), label: "other process", classPrefixes: ["Fixture"], objects: [])
        do { _ = try baseline.compare(to: foreign); fatalError("process mismatch accepted") }
        catch KcMemorySnapshot.ComparisonError.differentProcess {}
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try KcMemorySnapshots.export(third, to: url)
        let decoded = try JSONDecoder().decode(KcMemorySnapshot.self, from: Data(contentsOf: url))
        precondition(decoded.objects == third.objects && decoded.id == third.id)
        // Actual heap capture: the returned snapshot must not retain the target.
        var target: MGSnapshotFixture? = MGSnapshotFixture()
        weak var weakTarget = target
        let address = UInt(bitPattern: Unmanaged.passUnretained(target!).toOpaque())
        let live = KcMemorySnapshots.capture(label: "live", classPrefixes: ["MGSnapshotFixture"])
        precondition(live.objects.contains { $0.address == address })
        target = nil
        precondition(weakTarget == nil, "snapshot retained the inspected object")
        let released = KcMemorySnapshots.capture(label: "released", classPrefixes: ["MGSnapshotFixture"])
        let releasedDiff = try live.compare(to: released)
        precondition(releasedDiff.classes.first?.countDelta == -1)
        print("PASS snapshot counts/bytes, address reuse, growth, scope guards, JSON, live heap/release")
    }
}
