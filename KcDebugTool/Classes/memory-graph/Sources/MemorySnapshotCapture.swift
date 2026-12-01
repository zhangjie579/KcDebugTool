import Foundation

/// Synchronous API; call on a background serial queue. Capture is a live heap observation,
/// not a stop-the-world snapshot. Keep the same filter when comparing measurements.
public enum KcMemorySnapshots {
    private static let processSession = UUID()

    public static func capture(label: String, classPrefixes: [String] = []) -> KcMemorySnapshot {
        let scanner = MemoryGraphScanner(classPrefixes: classPrefixes)
        scanner.identifyObjects()
        return KcMemorySnapshot(processSession: processSession, label: label,
                                classPrefixes: classPrefixes, objects: scanner.objects.map {
            .init(address: $0.address, className: $0.className, size: $0.size)
        }, scanDuration: scanner.identifyDuration)
    }

    public static func export(_ snapshot: KcMemorySnapshot, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }
}
