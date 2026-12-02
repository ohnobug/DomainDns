# DomainDns

**English** | [简体中文](README.md)

A portable Windows x64 utility that extracts and deduplicates domains from pasted URLs, runs batch DNS queries, and looks up returned IP locations. Built with Lazarus / Free Pascal. The application UI is currently Chinese.

## Download

Get `DomainDns.exe` from [Releases](https://github.com/ohnobug/DomainDns/releases/latest), or extract `DomainDns-v1.0.0-windows-x64.zip`. Run the EXE directly; no Lazarus installation or additional DLLs are required. Release assets include `SHA256SUMS.txt` for the EXE and ZIP.

The input starts empty. No example domains, demonstration controls or query history are bundled.

## Usage

1. Paste multiple URLs or domains. Blank lines, spaces, commas and semicolons are accepted.
2. Choose A (default), AAAA, CNAME, MX, NS, TXT or SOA.
3. Use system DNS or specify an IPv4 DNS server.
4. Click **开始解析** (Start), or press Ctrl+Enter. **仅提取域名** extracts domains without querying DNS.
5. Select a row for complete records and locations. **复制全部结果** copies results; **导出 CSV** writes an Excel-friendly UTF-8 BOM CSV.

URLs may contain a scheme, port, credentials, path or query string. Internationalized domain names are supported and subdomains are preserved. IP literals, localhost and invalid input are excluded. Ignored tokens can be inspected in the input-status tooltip.

Up to 5,000 unique domains are processed by four DNS workers. Results retain input order and include multiple answers. Local cache is bypassed by default, and hosts-file overrides are excluded. Upstream resolvers may still serve cached data.

## IP locations and privacy

**查询 IP 地理位置** (Look up IP locations) is enabled by default for A / AAAA. Country, region, city and ISP are filled in separately after DNS completes. Location failures do not change successful DNS results.

HTTPS requests to [ipwho.is](https://ipwhois.io/documentation) contain resolved public IPs, not pasted URLs. Private, loopback and other local/reserved addresses are labeled locally. Successful results are cached for 24 hours within the running application; failures trigger a short cache/backoff, and quota exhaustion stops further requests. The free service has usage limits. Disable the checkbox for DNS-only queries.

Geolocation is approximate. CDN, Cloudflare and Anycast IPs may identify an edge network or registration location rather than the origin server. Place names use the service's Chinese localization.

The milliseconds column measures DNS time; total elapsed time also includes location requests. Stop cancels pending work. Requests already in progress finish or time out before the application closes.

## Build

Development environment: Windows, Lazarus 4.8, Free Pascal 3.2.2, x86_64-win64.

```powershell
.\build.ps1 -LazarusDir 'D:\lazarus' -Test
.\build.ps1 -LazarusDir 'D:\lazarus' -OutputDir 'dist\build' -Test
# Optional network checks
.\tests\core_tests.exe --live
.\tests\core_tests.exe --geo-live
.\package-release.ps1 -Version '1.0.0' -LazarusDir 'D:\lazarus'
```

Open `DomainDns.lpi` for IDE development. Controls are created in Pascal without `.lfm` files. Core modules are `main_form.pas` (UI), `dns_core.pas` (extraction and DNS), `ip_geo.pas` (HTTPS geolocation and cache), and `tests/core_tests.pas` (regression and optional network checks). Generated files, local query records, backups and release packages are excluded from source control.

## Updates and rollback

See [release notes](RELEASE_NOTES.md). Close the application before replacing its EXE with a verified Release version. Existing exported query files can be retained.
