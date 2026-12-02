import SwiftUI
import AppKit

struct QueryRow: Identifiable {
    let id = UUID()
    var domain: String, type: String
    var status = "等待查询", answer = "", location = "", ttl = "", elapsed = "", details = ""
    var complete = false
}
@MainActor final class DNSModel: ObservableObject {
    @Published var input = ""
    @Published var recordType = "A"
    @Published var server = ""
    @Published var lookupLocations = true
    @Published var busy = false
    @Published var rows: [QueryRow] = []
    @Published var message = "粘贴网址或域名后点击“开始解析”。"
    @Published var selection: UUID?
    private let locations = GeoCache()
    private var work: Task<Void, Never>?
    var selectedDetails: String { rows.first { $0.id == selection }.map { "\($0.domain) [\($0.type)] \($0.status)\n\($0.details)\n\nIP 地理位置：\n\($0.location)" } ?? "选中一行查看完整记录。" }
    func extract() {
        let result = DomainParser.extract(input)
        input = result.domains.joined(separator: "\n")
        message = "\(result.domains.count) 个域名 · 去重 \(result.duplicates) · 忽略 \(result.rejected)"
    }
    func start() {
        guard !busy else { return }
        let domains = DomainParser.extract(input)
        guard !domains.domains.isEmpty else { message = "未识别到有效域名，请检查输入。"; return }
        guard domains.domains.count <= 5000 else { message = "一次最多查询 5000 个域名。"; return }
        let resolver = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard resolver.isEmpty || IPAddress.valid(resolver, ipv4Only: true) else { message = "DNS 服务器需要填写 IPv4 地址，或留空使用系统默认。"; return }
        let type = recordType, geo = lookupLocations
        rows = domains.domains.map { QueryRow(domain: $0, type: type) }
        selection = rows.first?.id; busy = true
        message = "开始查询 · 去重 \(domains.duplicates) · 忽略 \(domains.rejected)"
        work = Task {
            await withTaskGroup(of: (Int, DNSResult, String).self) { group in
                var next = 0
                @MainActor func enqueue(_ index: Int) {
                    let domain = domains.domains[index]
                    rows[index].status = "正在查询"
                    group.addTask {
                        let result = await DNSService.query(domain: domain, type: type, server: resolver)
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.apply(result, index: index)
                            self.rows[index].location = geo && !result.addresses.isEmpty ? "正在查询位置" : (geo ? "无 IP 地址" : "未启用")
                        }
                        var mapped: [String] = []
                        if geo {
                            for ip in result.addresses where !Task.isCancelled {
                                let location = await self.locations.lookup(ip)
                                mapped.append(ip + " → " + location.text)
                            }
                        }
                        return (index, result, mapped.joined(separator: " ; "))
                    }
                }
                while next < min(4, domains.domains.count) { enqueue(next); next += 1 }
                for await (index, result, location) in group {
                    apply(result, index: index)
                    if !location.isEmpty { rows[index].location = location }
                    else if !geo { rows[index].location = "未启用" }
                    else { rows[index].location = Task.isCancelled ? "已取消" : "无 IP 地址" }
                    rows[index].complete = true
                    message = "已完成 \(rows.filter(\.complete).count) / \(rows.count)"
                    if !Task.isCancelled && next < domains.domains.count { enqueue(next); next += 1 }
                }
            }
            for index in rows.indices where !rows[index].complete { rows[index].status = "已取消"; rows[index].complete = true }
            message = Task.isCancelled ? "已停止，已获取结果保留。" : "完成 · \(rows.count) 个域名"
            busy = false
        }
    }
    private func apply(_ result: DNSResult, index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].status = result.status
        rows[index].answer = result.records.map { "\($0.type) \($0.value)" }.joined(separator: " ; ")
        rows[index].ttl = result.records.map { String($0.ttl) }.joined(separator: " / ")
        rows[index].elapsed = String(result.milliseconds)
        rows[index].details = result.details
    }
    func stop() { work?.cancel(); message = "正在停止，等待当前 DNS 请求返回…" }
    func text(csv: Bool) -> String {
        let header = ["域名", "类型", "状态", "解析结果", "IP 地理位置", "TTL(秒)", "耗时(ms)", "详细记录"]
        let data = [header] + rows.map { [$0.domain, $0.type, $0.status, $0.answer, $0.location, $0.ttl, $0.elapsed, $0.details] }
        return data.map { line in line.map { csv ? CSV.cell($0) : $0.replacingOccurrences(of: "\n", with: " | ") }.joined(separator: csv ? "," : "\t") }.joined(separator: "\r\n")
    }
    func copy() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text(csv: false), forType: .string) }
    func export() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "dns-results.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ("\u{feff}" + text(csv: true)).write(to: url, atomically: true, encoding: .utf8); message = "已导出：\(url.lastPathComponent)" }
        catch { message = "导出失败：\(error.localizedDescription)" }
    }
}
struct MainView: View {
    @ObservedObject var model: DNSModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("批量域名 DNS 查询").font(.largeTitle.bold())
            Text("粘贴网址或域名 → 自动提取、去重 → 批量解析").foregroundStyle(.secondary)
            HStack {
                Text("输入列表").font(.headline)
                Button("粘贴") { model.input = NSPasteboard.general.string(forType: .string) ?? "" }.disabled(model.busy)
                Button("清空") { model.input = ""; model.rows = [] }.disabled(model.busy)
                Button("仅提取域名") { model.extract() }.disabled(model.busy)
                Spacer(); Text("最多 5000 个域名").foregroundStyle(.secondary)
            }
            TextEditor(text: $model.input).font(.system(.body, design: .monospaced)).frame(height: 145)
                .padding(4).background(.background).overlay(RoundedRectangle(cornerRadius: 6).stroke(.gray.opacity(0.4)))
                .disabled(model.busy)
            HStack {
                Picker("记录类型", selection: $model.recordType) { ForEach(["A", "AAAA", "CNAME", "MX", "NS", "TXT", "SOA"], id: \.self) { Text($0) } }.frame(width: 165)
                TextField("DNS IPv4（留空为系统默认）", text: $model.server).frame(width: 240)
                Toggle("查询 IP 地理位置", isOn: $model.lookupLocations)
                Spacer()
                Button("开始解析") { model.start() }.keyboardShortcut(.return, modifiers: .command).disabled(model.busy).buttonStyle(.bordered).foregroundStyle(Color.primary)
                Button("停止") { model.stop() }.disabled(!model.busy)
            }
            HStack { Text("解析结果").font(.headline); Button("复制全部结果") { model.copy() }.disabled(model.rows.isEmpty); Button("导出 CSV") { model.export() }.disabled(model.rows.isEmpty); Spacer() }
            Text("位置来自 ipwho.is（联网）；CDN 地址可能显示边缘网络或登记位置。选中一行查看完整记录。").font(.caption).foregroundStyle(.secondary)
            Table(model.rows, selection: $model.selection) {
                TableColumn("域名", value: \.domain).width(min: 160, ideal: 190)
                TableColumn("状态", value: \.status).width(min: 65, ideal: 100)
                TableColumn("解析结果", value: \.answer).width(min: 160, ideal: 260)
                TableColumn("IP 地理位置", value: \.location).width(min: 190, ideal: 330)
                TableColumn("TTL / 秒", value: \.ttl).width(min: 65, ideal: 80)
                TableColumn("耗时 / ms", value: \.elapsed).width(75)
            }.frame(minHeight: 130)
            ScrollView([.horizontal, .vertical]) { Text(model.selectedDetails).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 90).padding(8).background(Color.secondary.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 6))
            Text(model.message).font(.callout).foregroundStyle(.secondary)
        }.padding(20).frame(minWidth: 1050, minHeight: 700).background(Color(NSColor.windowBackgroundColor))
    }
}
@MainActor func exportScreenshot(_ path: String) throws {
    _ = NSApplication.shared
    let view = NSHostingView(rootView: MainView(model: DNSModel()))
    view.frame = NSRect(x: 0, y: 0, width: 1280, height: 760)
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    view.wantsLayer = true; view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw NSError(domain: "Screenshot", code: 1) }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw NSError(domain: "Screenshot", code: 2) }
    try data.write(to: URL(fileURLWithPath: path)); window.orderOut(nil)
}
@main @MainActor struct DomainDnsApp: App {
    @StateObject private var model = DNSModel()
    init() {
        if let index = CommandLine.arguments.firstIndex(of: "--screenshot"), CommandLine.arguments.count > index + 1 {
            do { try exportScreenshot(CommandLine.arguments[index + 1]); exit(0) } catch { fputs("Screenshot failed: \(error)\n", stderr); exit(1) }
        }
    }
    var body: some Scene { WindowGroup("DomainDns") { MainView(model: model) }.defaultSize(width: 1280, height: 760) }
}
