// Minimal HTTP/1.1 server on the local network (GET/HEAD, one request per connection), announced over Bonjour:
// a sleeping Mac's Wi-Fi only wakes for announced services, so the TV can wake it by tuning in.
import Foundation
import Network

struct HTTPResponse {
    var status = "200 OK"
    var body: Data
    var type: String
    var cache = "no-cache"
    static let notFound = HTTPResponse(status: "404 Not Found", body: Data("not found\n".utf8), type: "text/plain")
}

final class Server {
    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    private let handler: (String, String, String) -> HTTPResponse   // (path, host header, client IP) -> response; may block
    var onReady: () -> Void = {}

    init(handler: @escaping (String, String, String) -> HTTPResponse) { self.handler = handler }

    func stop() { listener?.stateUpdateHandler = nil; listener?.cancel(); listener = nil; port = 0 }

    /// listens on the first free port from `first` (tries 20)
    func start(first: UInt16) {
        func attempt(_ p: UInt16) {
            guard Int(p) < Int(first) + 20, p < .max, let l = try? NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: p)!) else {
                log("no free port from \(first)"); return
            }
            l.service = NWListener.Service(name: "Telly FM", type: "_http._tcp")
            l.newConnectionHandler = { [weak self] c in self?.serve(c) }
            l.stateUpdateHandler = { [weak self] st in
                switch st {
                case .ready: self?.port = p; self?.onReady(); log("serving on port \(p)")
                case .failed: l.cancel(); attempt(p + 1)
                default: break
                }
            }
            listener = l
            l.start(queue: .global())
        }
        attempt(first)
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: .global())
        var got = Data()
        func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, err in
                guard let self = self else { c.cancel(); return }
                if let d = data { got.append(d) }
                if let end = got.range(of: Data("\r\n\r\n".utf8)) {
                    self.respond(c, head: String(decoding: got[..<end.lowerBound], as: UTF8.self))
                } else if done || err != nil || got.count > 32768 {
                    c.cancel()
                } else { receive() }
            }
        }
        receive()
    }

    private func respond(_ c: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let req = lines[0].split(separator: " ")
        let host = lines.dropFirst().first { $0.lowercased().hasPrefix("host:") }.map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
            .map { String($0.unicodeScalars.filter { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.:-[]").contains($0) }) }  // goes into M3U/XML
            .flatMap { $0.isEmpty ? nil : $0 } ?? "localhost:\(port)"
        guard req.count >= 2, req[0] == "GET" || req[0] == "HEAD" else {
            return send(c, HTTPResponse(status: "405 Method Not Allowed", body: Data(), type: "text/plain"), head: false)
        }
        let path = String(req[1].split(separator: "?", maxSplits: 1).first ?? "/")
        var client = "?"
        if case .hostPort(let h, _) = c.endpoint { client = "\(h)" }
        send(c, handler(path, host, client), head: req[0] == "HEAD")
    }

    private func send(_ c: NWConnection, _ r: HTTPResponse, head: Bool) {
        let top = "HTTP/1.1 \(r.status)\r\nContent-Type: \(r.type)\r\nContent-Length: \(r.body.count)\r\nCache-Control: \(r.cache)\r\n"
            + "Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        c.send(content: Data(top.utf8) + (head ? Data() : r.body), completion: .contentProcessed { _ in c.cancel() })
    }
}

/// this Mac's address on the local network (Wi-Fi or Ethernet), for the playlist link
func localIP() -> String? {
    var ifa: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifa) == 0 else { return nil }
    defer { freeifaddrs(ifa) }
    var best: String?
    for p in sequence(first: ifa!, next: { $0.pointee.ifa_next }) {
        let a = p.pointee
        guard let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), (a.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, (a.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        let ip = String(cString: host), name = String(cString: a.ifa_name)
        if ip.hasPrefix("169.254") { continue }   // self-assigned (no DHCP): a TV can't reach it
        if name.hasPrefix("en") { return ip }
        if best == nil { best = ip }
    }
    return best
}
