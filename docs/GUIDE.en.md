# DomainDns user guide

[简体中文](GUIDE.zh-CN.md)

## 1. Choose the correct download

Open **Releases → Assets**. The automatically generated “Source code” archives are for developers.

| Computer | Download |
| --- | --- |
| Windows 10 / 11, 64-bit | `DomainDns.exe`, or the `windows-x64.zip` package |
| Apple Silicon Mac, M-series chip | The `macos-arm64.zip` package |
| Intel Mac | The `macos-x64.zip` package |

Mac users can check **Apple menu → About This Mac**. Extract the ZIP, drag `DomainDns.app` to Applications, then open it. macOS 13 or newer is required. Mac packages are not Developer ID signed or Apple notarized. If macOS blocks an app, verify its source/checksum and follow [Apple's security guidance](https://support.apple.com/102445).

## 2. Paste URLs or domains

The input starts empty, with no bundled examples or history.

![Windows application](images/windows-start.png)

Paste your list in the large input box. Use one domain per line, or separate entries with spaces, commas or semicolons. Both plain domains and URLs with schemes, paths, credentials, ports or query strings are accepted.

**粘贴** replaces the input with clipboard text. **清空** clears it. **仅提取域名** extracts and deduplicates domains without sending DNS queries.

## 3. Run a query

For a first query, keep record type **A** and default DNS, then click **开始解析**. A looks up IPv4 addresses; choose AAAA for IPv6. CNAME, MX, NS, TXT and SOA are also supported.

On Windows choose **系统默认**; on Mac leave the DNS field blank for system DNS. Enter an IPv4 address to select a specific resolver. A batch can contain up to 5,000 unique domains.

Use **Ctrl+Enter** on Windows or **Command+Enter** on Mac. **停止** cancels queued tasks; requests already sent finish or time out.

The native Mac interface uses the same workflow:

![Native macOS application](images/macos-main.png)

## 4. Read the results

| Label | Meaning |
| --- | --- |
| 成功 | The selected DNS record type was returned; website availability is a separate question |
| 域名不存在 / NXDOMAIN | The resolver reports that the domain does not exist |
| 无此类型记录 | No record of the selected type was returned |
| 查询超时 / 失败 | Check your network or try another resolver |
| 解析结果 | DNS answers, including multiple IP addresses when present |
| IP 地理位置 | The location and ISP corresponding to each IP |
| TTL / 秒 | DNS time-to-live in seconds |
| 耗时 / ms | DNS duration; overall elapsed time also includes location requests |

Select a row to see complete details below the table. On Windows, resize columns or use the horizontal scrollbar to see long values.

## 5. Understand IP locations

**查询 IP 地理位置** is enabled by default. Resolved public IPs are sent to ipwho.is over HTTPS; the original pasted URLs are not sent. Location failures do not invalidate successful DNS answers. Turn the option off for DNS-only queries.

CDN, Cloudflare and Anycast addresses may show an edge network or registration location rather than an origin server. Successful locations are cached for 24 hours within the current application session. The service has free usage limits; a quota message means you should retry later.

## 6. Save your results

- **复制全部结果** copies all current rows for pasting into Excel or a text editor.
- **导出 CSV** opens a save dialog. The UTF-8 BOM CSV contains DNS records and locations.

Wait for completion before exporting if you need the full batch. Export anything you want to keep before closing; input and query history are not saved automatically.

## Troubleshooting

No domains extracted: check for IP literals, localhost, file paths or invalid domain characters.

Different results on Mac and Windows: different resolvers, caches, network locations and CDN routing can produce different answers.

Location service unavailable: check the DNS result first, then your Internet connection or the service quota. You can continue with DNS-only queries.

Updating: close the old app before replacing its EXE or `.app`. Existing exported CSV files can be retained.
