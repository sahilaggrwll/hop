import Foundation
import HopCore

// Used by test/run.sh. Runs the real server with a scripted user in place of the menu bar app.
// Arguments: "codes", which checks one-time code detection and exits, or: port, "pair" | "nopair" | "deny" | "console"
// "console" is for trying the real phone app: it prints what arrives and sends JSON typed in.
// A file name after "console" keeps the pairing, so the server can be stopped and started.
if CommandLine.arguments[1] == "codes" { exit(checkCodes() ? 0 : 1) }
let mode = CommandLine.arguments[2]
let server = Server(name: "Test Mac")
setvbuf(stdout, nil, _IOLBF, 0)

server.allowPairing = mode != "nopair"
server.onListening = { print("listening \($0)") }
server.onListenError = { print("error \($0)") }
server.onPairingCode = { code, confirm in
    print("code \(code)")
    if mode == "deny" { server.allowPairing = false } else { confirm() }
}
let keyFile = CommandLine.arguments.count > 3 ? URL(filePath: CommandLine.arguments[3]) : nil
server.key = keyFile.flatMap { try? Data(contentsOf: $0) }
server.onPaired = { key, phone in
    if let keyFile { try? key.write(to: keyFile) }
    print("paired \(phone)")
}
server.onPairingEnded = { print("pairing ended") }
server.onConnect = { print("connected \($0["name"] ?? "?")") }
server.onDisconnect = { print("disconnected") }
server.onMessage = { message in
    if mode == "console" {
        let json = try! JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes])
        print("got \(String(decoding: json, as: UTF8.self))")
    } else {
        // Send everything back so the phone side can compare it.
        server.send(["t": "echo", "was": message])
    }
}
if mode == "console" {
    Thread.detachNewThread {
        while let line = readLine() {
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? Message else { continue }
            DispatchQueue.main.async { server.send(json) }
        }
    }
}
server.start(port: UInt16(CommandLine.arguments[1])!)
RunLoop.main.run()
