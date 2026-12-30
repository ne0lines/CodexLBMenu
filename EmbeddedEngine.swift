import Foundation

enum MenuProfile {
    static let preview = CommandLine.arguments.contains("--preview")
    static let port = preview ? 12455 : 2455
    static let baseURL = "http://127.0.0.1:\(port)"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
}

@MainActor
final class EmbeddedEngine {
    private let resources: URL?
    init(resources: URL? = Bundle.main.resourceURL) { self.resources = resources }

    private var child: Process?
    private var pipe: Pipe?
    private(set) var access: String?
    var onChange: ((String?) -> Void)?
    var running: Bool { child?.isRunning == true && access != nil }

    func start() {
        guard child == nil, let resources else { return }
        let runtime = resources.appendingPathComponent("Engine")
        let process = Process()
        let input = Pipe()
        let instance = UUID().uuidString
        let secret = UUID().uuidString
        let preview = FileManager.default.temporaryDirectory.appendingPathComponent(instance)
        process.executableURL = runtime.appendingPathComponent("bin/python3.13")
        process.arguments = ["-IB", runtime.appendingPathComponent("menu_engine.py").path]
        process.currentDirectoryURL = runtime
        process.standardInput = input
        // Upstream may print a first-run bootstrap credential. Never send it to Console.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] finished in
            if MenuProfile.preview { try? FileManager.default.removeItem(at: preview) }
            Task { @MainActor in
                guard let self, self.child === finished else { return }
                self.child = nil
                self.pipe = nil
                self.access = nil
                switch finished.terminationStatus {
                case 48: self.onChange?("Port \(MenuProfile.port) is already in use. The other service was left running.")
                case 65: self.onChange?("Cannot open ~/.codex-lb. Check permissions and the matching database and key. No credentials were replaced.")
                default: self.onChange?("Local engine stopped (\(finished.terminationStatus)).")
                }
            }
        }
        do {
            if MenuProfile.preview {
                try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                process.arguments! += ["--preview", preview.path, "--port", String(MenuProfile.port)]
            }
            try process.run()
            child = process
            pipe = input
            try input.fileHandleForWriting.write(contentsOf: Data("\(instance) \(secret)\n".utf8))
        } catch {
            stop()
            if MenuProfile.preview { try? FileManager.default.removeItem(at: preview) }
            onChange?(error.localizedDescription)
            return
        }
        Task {
            // Verify ownership before handing a listener any saved login or session cookie.
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let probe = URLRequest(url: URL(string: MenuProfile.baseURL + "/health/menu")!,
                                   cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1)
            let deadline = Date().addingTimeInterval(60)
            while child === process && process.isRunning {
                if let (bytes, _) = try? await session.data(for: probe),
                   bytes == Data(instance.utf8), child === process, process.isRunning {
                    access = secret
                    onChange?(nil)
                    return
                }
                if Date() >= deadline {
                    stop()
                    onChange?("Local engine startup timed out.")
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    func stop() {
        access = nil
        child = nil
        try? pipe?.fileHandleForWriting.close()
        pipe = nil
    }
}
