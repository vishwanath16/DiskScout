import Foundation

public struct SimulatorDevice: Sendable, Hashable {
    public let udid: String
    public let name: String
    public let runtime: String
    public let dataPath: String?
    public let availabilityError: String?

    public init(udid: String, name: String, runtime: String, dataPath: String?, availabilityError: String?) {
        self.udid = udid
        self.name = name
        self.runtime = runtime
        self.dataPath = dataPath
        self.availabilityError = availabilityError
    }

    /// The device's folder (parent of its data folder).
    public var devicePath: String? { dataPath.map { ($0 as NSString).deletingLastPathComponent } }
}

/// Xcode simulators via `xcrun simctl`. Only used when developer tools are
/// installed (running `xcrun` without them would pop up an installer dialog).
public enum Simulators {
    public static var developerToolsInstalled: Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Simulators whose runtime is no longer installed.
    public static func unavailableDevices() -> [SimulatorDevice] {
        guard developerToolsInstalled,
              let data = try? run(["simctl", "list", "devices", "unavailable", "-j"]) else { return [] }
        return parse(data)
    }

    static func parse(_ data: Data) -> [SimulatorDevice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = json["devices"] as? [String: [[String: Any]]] else { return [] }
        var result: [SimulatorDevice] = []
        for (runtime, list) in devices {
            let runtimeName = runtime.components(separatedBy: ".").last?
                .replacingOccurrences(of: "-", with: " ") ?? runtime
            for device in list {
                guard let udid = device["udid"] as? String, (device["isAvailable"] as? Bool) != true else { continue }
                result.append(SimulatorDevice(
                    udid: udid, name: device["name"] as? String ?? udid, runtime: runtimeName,
                    dataPath: device["dataPath"] as? String, availabilityError: device["availabilityError"] as? String
                ))
            }
        }
        return result.sorted { $0.name < $1.name }
    }

    /// Permanently deletes simulators (Xcode's own tool; they don't go to the Trash).
    public static func delete(udids: [String]) throws {
        guard !udids.isEmpty else { return }
        _ = try run(["simctl", "delete"] + udids)
    }

    @discardableResult
    static func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw NSError(domain: "DiskScout.Simulators", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? "simctl failed" : message])
        }
        return data
    }
}
