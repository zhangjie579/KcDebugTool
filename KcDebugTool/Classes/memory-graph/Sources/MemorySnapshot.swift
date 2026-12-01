import Foundation

/// Value-only snapshots never retain the inspected objects. Addresses are observations,
/// not allocation identities: the allocator can reuse the same address between scans.
public struct KcMemorySnapshot: Codable {
    public struct Object: Codable, Hashable {
        public let address: UInt
        public let className: String
        public let size: Int
        public init(address: UInt, className: String, size: Int) {
            self.address = address; self.className = className; self.size = size
        }
    }
    public let id: UUID
    public let processSession: UUID
    public let label: String
    public let capturedAt: Date
    public let classPrefixes: [String]
    public let objects: [Object]
    public let scanDuration: TimeInterval

    public init(processSession: UUID, label: String, classPrefixes: [String],
                objects: [Object], scanDuration: TimeInterval = 0) {
        id = UUID(); self.processSession = processSession; self.label = label
        capturedAt = Date(); self.classPrefixes = Array(Set(classPrefixes)).sorted()
        self.objects = objects; self.scanDuration = scanDuration
    }

    public func compare(to current: KcMemorySnapshot) throws -> KcMemorySnapshotDiff {
        guard processSession == current.processSession else { throw ComparisonError.differentProcess }
        guard classPrefixes == current.classPrefixes else { throw ComparisonError.differentFilter }
        let before = Dictionary(grouping: objects, by: \.className)
        let after = Dictionary(grouping: current.objects, by: \.className)
        let rows = Set(before.keys).union(after.keys).map { name -> KcMemorySnapshotDiff.ClassChange in
            let old = before[name] ?? [], new = after[name] ?? []
            let oldSet = Set(old), newSet = Set(new)
            return .init(className: name, beforeCount: old.count, afterCount: new.count,
                         beforeBytes: old.reduce(0) { $0 + $1.size },
                         afterBytes: new.reduce(0) { $0 + $1.size },
                         added: newSet.subtracting(oldSet).sorted { $0.address < $1.address },
                         removed: oldSet.subtracting(newSet).sorted { $0.address < $1.address },
                         matchingAddressCount: oldSet.intersection(newSet).count)
        }.sorted {
            if $0.countDelta != $1.countDelta { return $0.countDelta > $1.countDelta }
            return $0.className < $1.className
        }
        return .init(baselineID: id, currentID: current.id, classes: rows)
    }

    public enum ComparisonError: Error { case differentProcess, differentFilter }
}

public struct KcMemorySnapshotDiff: Codable {
    public struct ClassChange: Codable {
        public let className: String
        public let beforeCount: Int
        public let afterCount: Int
        public let beforeBytes: Int
        public let afterBytes: Int
        public let added: [KcMemorySnapshot.Object]
        public let removed: [KcMemorySnapshot.Object]
        public let matchingAddressCount: Int
        public var countDelta: Int { afterCount - beforeCount }
        public var bytesDelta: Int { afterBytes - beforeBytes }
    }
    public let baselineID: UUID
    public let currentID: UUID
    public let classes: [ClassChange]
}

/// Requires every adjacent sample to grow. This is a growth candidate, not proof of a leak.
public enum KcMemoryGrowth {
    public static func growingClasses(in snapshots: [KcMemorySnapshot]) throws -> [String] {
        guard snapshots.count >= 3 else { return [] }
        var growing: Set<String>?
        for index in 1..<snapshots.count {
            let diff = try snapshots[index - 1].compare(to: snapshots[index])
            let increased = Set(diff.classes.filter { $0.countDelta > 0 }.map(\.className))
            growing = growing.map { $0.intersection(increased) } ?? increased
        }
        return (growing ?? []).sorted()
    }
}
