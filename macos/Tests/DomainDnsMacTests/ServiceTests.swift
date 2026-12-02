import XCTest
@testable import DomainDnsMac
final class ServiceTests: XCTestCase {
    func testSystemDNSLookup() async {
        let result = await DNSService.query(domain: "example.com", type: "A", server: "")
        XCTAssertTrue(result.success, result.details)
        XCTAssertFalse(result.addresses.isEmpty)
    }
    func testDomainExtraction() {
        let result = DomainParser.extract("HTTPS://Example.com/a\n\nEXAMPLE.COM,sub.example.org:443/path localhost bad_host.com")
        XCTAssertEqual(result.domains, ["example.com", "sub.example.org"])
        XCTAssertEqual(result.duplicates, 1); XCTAssertEqual(result.rejected, 2)
        XCTAssertNil(DomainParser.normalize("http://127.0.0.1/example.com"))
        XCTAssertEqual(DomainParser.normalize("https://例子.测试/"), "xn--fsqu00a.xn--0zwm56d")
    }
    func testDNSParsing() {
        let output = ";; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1\nexample.com. 60 IN A 1.1.1.1\nexample.com. 60 IN A 8.8.8.8\n"
        let result = DNSService.parse(output, type: "A")
        XCTAssertTrue(result.success); XCTAssertEqual(result.addresses, ["1.1.1.1", "8.8.8.8"])
        XCTAssertEqual(result.records.map(\.ttl), [60, 60])
        XCTAssertFalse(DNSService.parse("status: NXDOMAIN", type: "A").success)
    }
    func testIPAndCSV() {
        XCTAssertTrue(IPAddress.isPublic("1.1.1.1")); XCTAssertTrue(IPAddress.valid("2606:4700::1111"))
        XCTAssertFalse(IPAddress.isPublic("192.168.1.1")); XCTAssertFalse(IPAddress.isPublic("::1"))
        XCTAssertFalse(IPAddress.valid("1.1.1.1/evil")); XCTAssertFalse(IPAddress.isPublic("::ffff:192.168.1.1"))
        XCTAssertEqual(CSV.cell("=1+1"), "\"'=1+1\"")
        XCTAssertEqual(CSV.cell("a,\"b\""), "\"a,\"\"b\"\"\"")
    }
    func testLocationErrors() {
        XCTAssertFalse(GeoService.parse(Data(), status: 429).success)
        XCTAssertEqual(GeoService.parse(Data(), status: 429).retryAfter, 86400)
        let data = Data(#"{"success":true,"country":"中国","region":"北京","city":"北京","connection":{"isp":"ISP"}}"#.utf8)
        XCTAssertEqual(GeoService.parse(data, status: 200).text, "中国 / 北京 (ISP)")
    }
}
