import CryptoKit
import Foundation

/// The optional helper owns the extension database and runs compatible APK and JAR packages.
@MainActor
final class ExtensionRuntime {
    static let version = "v2.4.2373"
    #if arch(arm64)
    static let architecture = "arm64"
    static let checksum = "5834598a6bba5e385b70a34ffb987ee2dda485ae20c28326ff9d38671e32d964"
    #else
    static let architecture = "x64"
    static let checksum = "c83a4388bcb55a7ebd79d075803c1eba6dc8ebea70e52a3cf88d70b2780fdce4"
    #endif
    static let archive = "Suwayomi-Server-\(version)-macOS-\(architecture)"
    private let home: URL
    private var executable: URL { home.appendingPathComponent(Self.archive) }
    private var process: Process?
    private var connection: ExtensionAPI?

    init(home: URL) { self.home = home }
    var installed: Bool { FileManager.default.isExecutableFile(atPath: executable.appendingPathComponent("jre/bin/java").path) }
    var running: Bool { process?.isRunning == true && connection != nil }

    func install() async throws {
        let address = "https://github.com/Suwayomi/Suwayomi-Server/releases/download/\(Self.version)/\(Self.archive).tar.gz"
        let (file, response) = try await URLSession.shared.download(from: URL(string: address)!)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ReadingError("Could not download the extension helper from GitHub.")
        }
        try await unpack(file)
    }

    func unpack(_ file: URL) async throws {
        let (archive, checksum, destination) = (Self.archive, Self.checksum, executable)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try await Task.detached {
            let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
            guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == checksum else {
                throw ReadingError("The helper download did not match its expected checksum.")
            }
            let scratch = try ScratchFolder()
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xzf", file.path, "-C", scratch.url.path, "--strip-components", "1",
                             "\(archive)/jre", "\(archive)/bin/Suwayomi-Server.jar"]
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else { throw ReadingError("Unable to extract the extension helper.") }
            try FileManager.default.moveItem(at: scratch.url, to: destination)
        }.value
    }

    func start() async throws -> ExtensionAPI {
        if running, let connection { return connection }
        let runtime = Process()
        let port = Int.random(in: 49152...65535)
        let password = UUID().uuidString
        let api = ExtensionAPI(port: port, password: password)
        let state = home.appendingPathComponent("Data", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        let prefix = "-Dsuwayomi.tachidesk.config.server."
        // A private Java argument file keeps the per-launch password out of the process list.
        let temp = try ScratchFolder()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.url.path)
        let auth = temp.url.appendingPathComponent("auth")
        try Data("\(prefix)authPassword=\(password)".utf8).write(to: auth)
        runtime.executableURL = executable.appendingPathComponent("jre/bin/java")
        runtime.currentDirectoryURL = executable
        runtime.arguments = [
            "-Xmx512m", "-Djava.awt.headless=true", prefix + "rootDir=" + state.path,
            prefix + "ip=127.0.0.1", prefix + "port=\(port)", prefix + "webUIEnabled=false",
            prefix + "initialOpenInBrowserEnabled=false", prefix + "systemTrayEnabled=false",
            prefix + "authMode=BASIC_AUTH", prefix + "authUsername=mihon", "@\(auth.path)",
            "-jar", "bin/Suwayomi-Server.jar",
        ]
        runtime.standardOutput = FileHandle.nullDevice
        runtime.standardError = FileHandle.nullDevice
        try runtime.run()
        process = runtime
        defer { withExtendedLifetime(temp) {} }
        do {
            for _ in 0..<160 {
                guard runtime.isRunning else { break }
                try await Task.sleep(for: .milliseconds(250))
                do {
                    try await api.checkConnection()
                    connection = api
                    return api
                } catch let error as URLError where error.code == .cannotConnectToHost {
                    continue
                }
            }
            throw ReadingError("The extension helper could not start. Close any other Mihon windows and try again.")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let process, process.isRunning { process.terminate() }
        process = nil
        connection = nil
    }
}
