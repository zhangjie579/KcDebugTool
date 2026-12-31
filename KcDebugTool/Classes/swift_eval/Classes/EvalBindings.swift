import Foundation
import ObjectiveC

/// 生成文件通过固定前缀的 ObjC 类名被发现，业务模块无需增加启动代码。
public protocol SwiftEvalBindingProvider {
    static func install(in table: SwiftEvalBindings)
}

extension EvalArguments {
    /// 匹配时只做参数转换，不触发业务调用。Optional.none 也是成功的匹配。
    public func accepts<T>(_ index: Int, _ target: T.Type) -> Bool {
        do {
            _ = try decoded(index, as: target)
            return true
        } catch {
            return false
        }
    }

    /// 字面量整数由解析器统一存为 Int64。借助 NSNumber 做精确桥接，拒绝溢出和小数截断。
    public func decoded<T>(_ index: Int, as target: T.Type = T.self) throws -> T {
        let item = try value(at: index)
        let raw: Any?
        switch item {
        case .address where target is AnyClass:
            raw = try object(at: index)
        case .address(let address):
            raw = NSNumber(value: address)
        case .int(let value):
            raw = NSNumber(value: value)
        case .double(let value):
            raw = NSNumber(value: value)
        default:
            raw = item.anyValue
        }
        if let value = raw as? T { return value }
        throw EvalError(kind: .argument, message: "参数 \(index + 1) 不能转换为 \(target)")
    }
}

/// 使用编译器生成的直接调用，独立于 LC_SYMTAB。注册阶段不执行任何业务 getter。
public final class SwiftEvalBindings {
    public enum Kind: Hashable {
        case get, set, method, typeGet, typeSet, typeMethod, initializer
    }

    public typealias Handler = (EvalArguments) throws -> EvalReturn

    private struct Key: Hashable {
        let owner: ObjectIdentifier
        let kind: Kind
        let name: String
        let labels: [String]
    }

    private struct Entry {
        let signature: String
        let accepts: (EvalArguments) -> Bool
        let call: (Any?, EvalArguments) throws -> EvalReturn
    }

    static let shared: SwiftEvalBindings = {
        let table = SwiftEvalBindings()
        for name in SEMachOSymbolResolver.bindingProviderNames() {
            let provider = NSClassFromString(name) as? SwiftEvalBindingProvider.Type
            provider?.install(in: table)
        }
        table.installed = true
        return table
    }()

    private init() {}
    private var installed = false
    private var owners: [ObjectIdentifier: Any.Type] = [:]
    private var names: [String: Set<ObjectIdentifier>] = [:]
    private var entries: [Key: [Entry]] = [:]

    /// 同名类型保留完整模块名。短名歧义时拒绝调用，避免误写另一个模块的单例。
    private func insert(_ owner: Any.Type, kind: Kind, name: String, labels: [String], entry: Entry) {
        guard !installed else { return }
        let id = ObjectIdentifier(owner)
        owners[id] = owner
        let full = String(reflecting: owner)
        for alias in [full, String(describing: owner), full.split(separator: ".").dropFirst().joined(separator: ".")]
        where !alias.isEmpty {
            names[alias, default: []].insert(id)
        }
        let key = Key(owner: id, kind: kind, name: name, labels: labels)
        entries[key, default: []].append(entry)
    }

    public func instance<T>(_ owner: T.Type, _ kind: Kind, _ name: String, _ labels: [String],
                            _ signature: String, accepts: @escaping (EvalArguments) -> Bool = { _ in true },
                            call: @escaping (T, EvalArguments) throws -> EvalReturn) {
        let entry = Entry(signature: signature, accepts: accepts) { object, args in
            guard let receiver = object as? T else {
                throw EvalError(kind: .argument, message: "接收者不是 \(owner)")
            }
            return try call(receiver, args)
        }
        insert(owner, kind: kind, name: name, labels: labels, entry: entry)
    }

    public func typeMember(_ owner: Any.Type, _ kind: Kind, _ name: String, _ labels: [String],
                           _ signature: String, accepts: @escaping (EvalArguments) -> Bool = { _ in true },
                           call: @escaping Handler) {
        let entry = Entry(signature: signature, accepts: accepts) { _, args in try call(args) }
        insert(owner, kind: kind, name: name, labels: labels, entry: entry)
    }

    func hasType(_ name: String) -> Bool { names[name] != nil }

    func registeredType(_ name: String) -> Any.Type? {
        guard let ids = names[name], ids.count == 1, let id = ids.first else { return nil }
        return owners[id]
    }

    func members(_ name: String) -> [String] {
        guard let ids = names[name] else { return [] }
        return Set(entries.keys.filter { ids.contains($0.owner) }.map(\.name)).sorted()
    }

    var catalog: [String: [String]] {
        var result: [ObjectIdentifier: Set<String>] = [:]
        for key in entries.keys { result[key.owner, default: []].insert(key.name) }
        return names.compactMapValues { ids in
            guard ids.count == 1, let id = ids.first else { return nil }
            return result[id]?.sorted()
        }
    }

    func descriptions(for type: Any.Type) -> [EvalTypeDescription.Member] {
        let id = ObjectIdentifier(type)
        return entries.filter { $0.key.owner == id }.flatMap { key, values in
            values.map {
                EvalTypeDescription.Member(name: key.name, signature: "[generated] " + $0.signature,
                                           address: nil, source: "generated", argumentCount: key.labels.count)
            }
        }.sorted { $0.signature < $1.signature }
    }

    func invoke(_ typeName: String, _ kind: Kind, _ name: String, _ args: EvalArguments) throws -> EvalReturn? {
        guard let ids = names[typeName] else { return nil }
        guard ids.count == 1, let owner = ids.first else {
            throw EvalError(kind: .unsupported, message: "类型 \(typeName) 不唯一，请指定模块名")
        }
        return try dispatch(owner, nil, kind, name, args)
    }

    func invokeInstance(_ value: Any, _ kind: Kind, _ name: String, _ args: EvalArguments) throws -> EvalReturn? {
        guard !entries.isEmpty else { return nil }
        // 用真实类型身份匹配值类型、嵌套类型和 KVO 子类，不依赖运行时类名的拼写。
        var current: Any.Type? = Swift.type(of: value)
        while let owner = current {
            if let result = try dispatch(ObjectIdentifier(owner), value, kind, name, args) { return result }
            guard let cls = owner as? AnyClass else { break }
            current = class_getSuperclass(cls)
        }
        return nil
    }

    private func dispatch(_ owner: ObjectIdentifier, _ object: Any?, _ kind: Kind,
                          _ name: String, _ args: EvalArguments) throws -> EvalReturn? {
        let key = Key(owner: owner, kind: kind, name: name, labels: args.labels)
        guard let entries = self.entries[key] else { return nil }
        // 先选出唯一匹配项，不能靠尝试执行多个重载消歧。
        let matches = entries.count == 1 ? entries : entries.filter { $0.accepts(args) }
        guard matches.count == 1, let entry = matches.first else {
            throw EvalError(kind: .argument, message: "无法唯一匹配 \(name) 的重载",
                            suggestion: entries.map(\.signature).joined(separator: "、"))
        }
        return try entry.call(object, args)
    }
}
