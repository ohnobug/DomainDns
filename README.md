# DomainDns · 批量域名 DNS 查询

[English](README.en.md) | **简体中文**

Windows / macOS 便携工具：粘贴多行网址或域名，自动提取和去重，批量查询 DNS，并显示解析 IP 的地理位置。Windows 使用 Lazarus / Free Pascal，Mac 使用原生 SwiftUI；当前界面为中文。

第一次使用请看 **[图文操作指南](docs/GUIDE.zh-CN.md)**，包含下载选择、界面截图、查询步骤、结果解释和常见问题。

## 下载与运行

从 [Releases](https://github.com/ohnobug/DomainDns/releases/latest) 下载：Windows 选择 `DomainDns.exe` 或 `DomainDns-v1.1.1-windows-x64.zip`；Apple M 系列 Mac 选择 `macos-arm64.zip`，Intel Mac 选择 `macos-x64.zip`。Mac 需要 macOS 13 或更新版本，解压后把 `.app` 拖入“应用程序”。无需安装开发工具。发布页附 SHA-256 校验文件。

![Windows 界面](docs/images/windows-start.png)

![macOS 界面](docs/images/macos-main.png)

程序启动时输入为空，不内置示例域名、演示入口或历史查询结果。

## 使用

1. 粘贴多行网址或域名，支持空行、空格、逗号和分号。
2. 选择 A（默认）、AAAA、CNAME、MX、NS、TXT 或 SOA。
3. 使用系统 DNS，或输入自定义 IPv4 DNS 服务器。
4. 点击“开始解析”或按 Ctrl+Enter；“仅提取域名”只整理输入。
5. 选中一行查看完整记录和 IP 位置，使用“复制全部结果”或“导出 CSV”。

支持协议、端口、路径、用户信息和中文域名，保留完整子域名。IP、localhost 及无效输入不会被当作域名查询。去重和忽略数量显示在输入框上方，悬停可查看未识别内容。

最多 5000 个去重域名，4 个 DNS 线程并发，保持输入顺序，保留多个答案。默认跳过本机 DNS 缓存、不使用 hosts 文件；上游 DNS 仍可能使用缓存。CSV 使用 UTF-8 BOM，可用 Excel 打开。

## IP 地理位置与隐私

“查询 IP 地理位置”默认开启，适用于 A / AAAA，显示国家、地区、城市和运营商。DNS 先显示，位置在独立线程补全；位置失败不影响 DNS 成功状态。

位置通过 HTTPS 向 [ipwho.is](https://ipwhois.io/documentation) 请求，只提交解析出的公网 IP，不提交粘贴的网址。私网、环回及链路本地等地址在本机标记。成功位置在本次运行期间缓存 24 小时；失败短暂缓存和退避，额度耗尽后停止请求。服务有免费用量限制，具体以服务文档为准。取消勾选即可只查 DNS。

地理位置是 IP 归属地参考。CDN / Cloudflare / Anycast 地址可能显示边缘网络或登记位置，无法据此确定源站所在地。地点名称使用服务返回的中文。

“耗时 / ms”表示 DNS 耗时，底部总耗时包含位置请求。停止取消未开始的任务，已发出的 DNS / HTTPS 请求等待返回或超时；关闭窗口也会等待这些请求结束。

## 构建

开发环境：Windows、Lazarus 4.8、Free Pascal 3.2.2、x86_64-win64。

```powershell
.\build.ps1 -LazarusDir 'D:\lazarus' -Test
.\build.ps1 -LazarusDir 'D:\lazarus' -OutputDir 'dist\build' -Test
# 可选网络检查
.\tests\core_tests.exe --live
.\tests\core_tests.exe --geo-live
# 构建发布包、文档和校验文件
.\package-release.ps1 -Version '1.1.1' -LazarusDir 'D:\lazarus'
```

也可在 Lazarus 中打开 `DomainDns.lpi`。界面由代码创建，不需要 `.lfm`。`main_form.pas` 负责窗口，`dns_core.pas` 负责提取和 DNS，`ip_geo.pas` 负责 HTTPS 位置查询与缓存，`tests/core_tests.pas` 包含回归和可选网络检查。

Mac 源码位于 `macos/`；在 Mac 的终端运行 `bash macos/build.sh 1.1.1` 可执行原生测试、生成 `.app`、截图和 ZIP。Mac 使用系统 `dig` 查询 DNS，位置查询使用 HTTPS。查询输出、个人数据、本地备份、编译产物和发布包不提交到源码仓库。

## 更新与恢复

见 [发布说明](RELEASE_NOTES.md)。先关闭程序，再用对应 Release 的已验证 EXE 替换。已导出的查询文件可以保留。

## 开源协议

本项目采用 [MIT 协议](LICENSE)，允许使用、修改和再分发。
