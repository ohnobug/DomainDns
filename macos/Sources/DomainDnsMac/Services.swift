import Foundation
import Darwin

struct DNSRecord: Equatable {
    var name: String, type: String, value: String
    var ttl: Int
}
struct DNSResult {
    var records: [DNSRecord] = []
    var status = "查询失败"
    var success = false
    var milliseconds = 0
    var details = ""
    var addresses: [String] { records.filter { ["A", "AAAA"].contains($0.type) }.map(\.value) }
}
enum DomainParser {
    static func normalize(_ raw: String) -> String? {
        let token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}\"',;！!"))
        let text = token.contains("://") ? token : (token.hasPrefix("//") ? "https:" + token : "https://" + token)
        guard let url = URL(string: text), var host = url.host?.lowercased() else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        guard host.utf8.count <= 253, (url.port == nil || (1...65535).contains(url.port!)) else { return nil }
        let pattern = #"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9]([a-z0-9-]{0,56}[a-z0-9])?)$"#
        return host.range(of: pattern, options: .regularExpression) == nil ? nil : host
    }
    static func extract(_ input: String) -> (domains: [String], rejected: Int, duplicates: Int) {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;，；<>\""))
        var seen = Set<String>(), domains: [String] = [], rejected = 0, duplicates = 0
        for token in input.components(separatedBy: separators) where !token.isEmpty {
            guard let host = normalize(token) else { rejected += 1; continue }
            if seen.insert(host).inserted { domains.append(host) } else { duplicates += 1 }
        }
        return (domains, rejected, duplicates)
    }
}
enum IPAddress {
    static func valid(_ ip: String, ipv4Only: Bool = false) -> Bool {
        guard !ip.utf8.contains(0) else { return false }
        var v4 = in_addr(), v6 = in6_addr()
        return ip.withCString { inet_pton(AF_INET, $0, &v4) == 1 || (!ipv4Only && inet_pton(AF_INET6, $0, &v6) == 1) }
    }
    static func isPublic(_ ip: String) -> Bool {
        guard valid(ip) else { return false }
        if ip.contains(":") {
            var address = in6_addr()
            _ = ip.withCString { inet_pton(AF_INET6, $0, &address) }
            let bytes = withUnsafeBytes(of: &address) { Array($0) }
            if bytes.prefix(10).allSatisfy({ $0 == 0 }) && bytes[10] == 255 && bytes[11] == 255 {
                return isPublic(bytes[12...15].map(String.init).joined(separator: "."))
            }
            return bytes[0] & 0xe0 == 0x20 && Array(bytes.prefix(4)) != [0x20, 1, 0x0d, 0xb8]
        }
        let b = ip.split(separator: ".").compactMap { Int($0) }
        return !(b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 ||
            (b[0] == 100 && (64...127).contains(b[1])) ||
            (b[0] == 169 && b[1] == 254) || (b[0] == 172 && (16...31).contains(b[1])) ||
            (b[0] == 192 && (b[1] == 168 || (b[1] == 0 && [0, 2].contains(b[2])))) ||
            (b[0] == 198 && ([18, 19].contains(b[1]) || (b[1] == 51 && b[2] == 100))) ||
            (b[0] == 203 && b[1] == 0 && b[2] == 113))
    }
}
enum DNSService {
    static func parse(_ output: String, type: String, milliseconds: Int = 0) -> DNSResult {
        var result = DNSResult(milliseconds: milliseconds, details: output)
        if output.contains("status: NXDOMAIN") { result.status = "域名不存在 (NXDOMAIN)"; return result }
        if output.contains("status: SERVFAIL") { result.status = "DNS 服务器失败"; return result }
        if output.contains("status: REFUSED") { result.status = "DNS 服务器拒绝"; return result }
        for line in output.components(separatedBy: .newlines) where !line.hasPrefix(";") {
            let fields = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard fields.count == 5, fields[2] == "IN", let ttl = Int(fields[1]),
                  fields[3] == type || fields[3] == "CNAME" else { continue }
            result.records.append(DNSRecord(name: String(fields[0]), type: String(fields[3]), value: String(fields[4]), ttl: ttl))
        }
        result.success = result.records.contains { $0.type == type }
        result.status = result.success ? "成功" : (output.contains("status: NOERROR") ? "无此类型记录" : "查询失败 / 超时")
        return result
    }
    static func query(domain: String, type: String, server: String) async -> DNSResult {
        await Task.detached(priority: .userInitiated) {
            let started = Date()
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/dig")
            var arguments = ["+time=3", "+tries=1", "+noall", "+answer", "+comments", "-t", type, domain + "."]
            if !server.isEmpty { arguments.insert("@" + server, at: 0) }
            process.arguments = arguments
            process.standardOutput = pipe; process.standardError = pipe
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return parse(String(decoding: data, as: UTF8.self), type: type, milliseconds: Int(Date().timeIntervalSince(started) * 1000))
            } catch { return DNSResult(status: "无法启动系统 dig", details: error.localizedDescription) }
        }.value
    }
}
struct GeoInfo {
    var text: String
    var success = false
    var retryAfter: TimeInterval = 0
}
struct GeoReply: Decodable {
    var ip: String?, success: Bool?, message: String?, country: String?, region: String?, city: String?
    struct Connection: Decodable { var isp: String? }
    var connection: Connection?
}
enum GeoService {
    static func parse(_ data: Data, status: Int) -> GeoInfo {
        if status == 429 { return GeoInfo(text: "位置服务额度已用完", retryAfter: 86400) }
        guard status == 200 else { return GeoInfo(text: "位置服务失败 (HTTP \(status))", retryAfter: 30) }
        guard let reply = try? JSONDecoder().decode(GeoReply.self, from: data), reply.success == true else {
            return GeoInfo(text: "未能获取位置", retryAfter: 30)
        }
        var parts: [String] = []
        for part in [reply.country, reply.region, reply.city].compactMap({ $0 }) where !part.isEmpty && !parts.contains(part) { parts.append(part) }
        guard !parts.isEmpty else { return GeoInfo(text: "未提供地理位置") }
        let isp = reply.connection?.isp ?? ""
        return GeoInfo(text: parts.joined(separator: " / ") + (isp.isEmpty ? "" : " (\(isp))"), success: true)
    }
    static func fetch(_ ip: String) async -> GeoInfo {
        var components = URLComponents(string: "https://ipwho.is")!
        components.path = "/" + ip
        components.queryItems = [URLQueryItem(name: "lang", value: "zh-CN"),
            URLQueryItem(name: "fields", value: "success,message,ip,country,region,city,connection.isp")]
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("DomainDns/1.1", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return parse(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { return GeoInfo(text: Task.isCancelled ? "已取消" : "位置查询失败（网络或服务不可用）", retryAfter: 30) }
    }
}
actor GeoCache {
    private var cache: [String: (Date, GeoInfo)] = [:]
    private var inFlight: [String: Task<GeoInfo, Never>] = [:]
    private var unavailableUntil = Date.distantPast
    private var unavailableText = "位置服务暂不可用"
    func lookup(_ ip: String) async -> GeoInfo {
        guard IPAddress.valid(ip) else { return GeoInfo(text: "无效 IP") }
        guard IPAddress.isPublic(ip) else { return GeoInfo(text: "内网 / 保留地址") }
        if let (expires, result) = cache[ip], expires > Date() { return result }
        if unavailableUntil > Date() { return GeoInfo(text: unavailableText) }
        if let task = inFlight[ip] { return await task.value }
        let task = Task { await GeoService.fetch(ip) }
        inFlight[ip] = task
        let result = await task.value
        inFlight[ip] = nil
        cache[ip] = (Date().addingTimeInterval(result.success ? 86400 : 30), result)
        if result.retryAfter > 0 { unavailableUntil = Date().addingTimeInterval(result.retryAfter); unavailableText = result.text }
        return result
    }
}
enum CSV {
    static func cell(_ value: String) -> String {
        let protected = ["=", "+", "-", "@", "\t", "\r"].contains(where: { value.hasPrefix($0) }) ? "'" + value : value
        return "\"" + protected.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
