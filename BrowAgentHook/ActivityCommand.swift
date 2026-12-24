import Foundation

/// `brow`: puts the progress of anything into the island.
enum ActivityCommand {
    private static let usage = """
        Show the progress of anything in Brow.

          brow run [--title <text>] -- <command>…   run a command, show its time and result
          brow show <id> <title> [options]           show or update an activity
          brow done <id> [<title>] [options]         finish it
          brow fail <id> [<title>] [options]         finish it as failed
          brow clear <id>                            remove it

        Options:
          --detail <text>       a second line
          --progress <0-100>    a progress bar
          --icon <name>         an SF Symbol, such as "shippingbox"
          --url <link>          what a click opens (http or https)

        """

    private struct UsageError: Error { let message: String }

    static func run(_ arguments: [String]) -> Int32 {
        do {
            switch arguments[0] {
            case "run":
                return try runCommand(Array(arguments.dropFirst()))
            case "show", "done", "fail", "clear":
                let body = try activity(arguments)
                // No reason for a script to stop.
                if BridgePost.post(body, to: "/activity", timeout: 5) == nil {
                    printError("Brow isn't running, or it refused the activity.")
                }
                return 0
            case "help", "--help", "-h":
                print(usage, terminator: "")
                return 0
            default:
                throw UsageError(message: "Unknown command: \(arguments[0])")
            }
        } catch {
            printError((error as? UsageError)?.message ?? error.localizedDescription)
            FileHandle.standardError.write(Data(usage.utf8))
            return 64
        }
    }

    // MARK: - show, done, fail, clear

    private static func activity(_ arguments: [String]) throws -> [String: Any] {
        let states = ["show": "running", "done": "done", "fail": "failed", "clear": "cleared"]
        var body: [String: Any] = ["state": states[arguments[0]] ?? "running"]
        var words: [String] = []
        var rest = arguments.dropFirst()
        while let word = rest.popFirst() {
            guard word.hasPrefix("--") else {
                words.append(word)
                continue
            }
            let name = String(word.dropFirst(2))
            guard ["detail", "progress", "icon", "url"].contains(name) else {
                throw UsageError(message: "Unknown option: \(word)")
            }
            guard let value = rest.popFirst() else { throw UsageError(message: "\(word) needs a value") }
            if name == "progress" {
                guard let percent = Double(value), (0...100).contains(percent) else {
                    throw UsageError(message: "--progress takes a number from 0 to 100")
                }
                body[name] = percent / 100
            } else {
                body[name] = value
            }
        }
        guard let id = words.first else { throw UsageError(message: "\(arguments[0]) needs an id") }
        body["id"] = id
        if words.count > 1 { body["title"] = words.dropFirst().joined(separator: " ") }
        if arguments[0] == "show", body["title"] == nil { throw UsageError(message: "show needs a title") }
        return body
    }

    // MARK: - run

    private static func runCommand(_ arguments: [String]) throws -> Int32 {
        guard let separator = arguments.firstIndex(of: "--"), separator + 1 < arguments.count else {
            throw UsageError(message: "run needs a command after --")
        }
        let command = Array(arguments[(separator + 1)...])
        var title = command.joined(separator: " ")
        if let flag = arguments[..<separator].firstIndex(of: "--title"), flag + 1 < separator {
            title = arguments[flag + 1]
        }
        let id = "run-\(getpid())"
        let folder = (FileManager.default.currentDirectoryPath as NSString).lastPathComponent
        func report(_ state: String, _ detail: String) {
            BridgePost.post(["id": id, "title": title, "detail": detail, "state": state], to: "/activity", timeout: 2)
        }
        report("running", folder)

        // The command takes over this terminal as if it had been started directly.
        // Ctrl-C reaches it too; this process only waits to report how it ended.
        for number in [SIGINT, SIGQUIT] { signal(number, SIG_IGN) }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGINT)
        sigaddset(&defaults, SIGQUIT)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))
        var argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) }
        argv.append(nil)
        defer { argv.forEach { free($0) } }

        let started = Date()
        var pid: pid_t = 0
        let error = posix_spawnp(&pid, command[0], nil, &attributes, argv, environ)
        guard error == 0 else {
            printError("\(command[0]): \(String(cString: strerror(error)))")
            report("failed", "Could not start")
            return 127
        }
        // `kill` and a closed terminal are meant for the command as well.
        let forwarded = [SIGTERM, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { kill(pid, number) }
            source.resume()
            return source
        }
        // Long commands stay listed as long as someone reports them.
        let heartbeat = DispatchSource.makeTimerSource(queue: .global())
        heartbeat.schedule(deadline: .now() + 300, repeating: 300)
        heartbeat.setEventHandler { report("running", folder) }
        heartbeat.resume()

        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        heartbeat.cancel()
        forwarded.forEach { $0.cancel() }
        let signalNumber = status & 0x7f
        let code = signalNumber == 0 ? (status >> 8) & 0xff : 128 + signalNumber
        let time = duration(Date().timeIntervalSince(started))
        report(code == 0 ? "done" : "failed", code == 0 ? "\(folder), \(time)" : "\(folder), exit code \(code) after \(time)")
        // End the way the command did, so that Ctrl-C also stops a loop around it.
        if [SIGINT, SIGTERM, SIGHUP].contains(signalNumber) {
            signal(signalNumber, SIG_DFL)
            kill(getpid(), signalNumber)
        }
        return code
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return total < 60 ? "\(total)s" : total < 3_600 ? "\(total / 60)m \(total % 60)s" : "\(total / 3_600)h \(total % 3_600 / 60)m"
    }

    private static func printError(_ message: String) {
        FileHandle.standardError.write(Data("brow: \(message)\n".utf8))
    }
}
