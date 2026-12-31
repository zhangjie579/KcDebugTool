import Foundation

/// 用于检查生成结果的独立输入，不属于运行时 Pod。
final class GeneratorProbe {
    static var shared = GeneratorProbe(value: 3)
    private(set) var value: Int
    var doubled: Int { value * 2 }
    var note: String?

    init(value: Int) { self.value = value }

    func update(_ value: Int, note: String? = nil) {
        self.value = value
        self.note = note
    }

    func convert(_ value: String) -> String { value }
    func convert(_ value: Int) -> String { String(value) }
    static func checked(_ value: Int) throws -> Int { value }
    subscript(_ index: Int) -> Int { value + index }

    private func hidden() {}
    func asynchronous() async {}
    func generic<T>(_ value: T) -> T { value }

    enum Mode: Int { case idle, active }
    enum State {
        case ready
        case message(text: String)
    }
}

extension GeneratorProbe {
    #if DEBUG
    var channel: String { "debug" }
    #else
    var channel: String { "internal" }
    #endif
}

struct GeneratorPoint {
    let x: Int
    var y: Int = 0
    var sum: Int { x + y }
}

func generatedGreeting(name: String) -> String { "Hello " + name }
