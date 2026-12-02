# v1.1.0 发布与恢复记录

日期：2026-12-02，Asia/Shanghai。

- 发布前没有线上 DomainDns Release。
- macOS 适配前检查点：`checkpoint-2026-12-02-before-macos`，提交 `e75ba4d4dd809fba7d7ce6ee6c918d1025a7f10b`，已推送远端；该基线已经移除原始示例域名。
- macOS 已验证源码：`49cc72299ad568de59d3d2a076923d287015dd83`；[原生双架构构建与测试](https://github.com/ohnobug/DomainDns/actions/runs/46864313210) 两个作业成功，包含系统 DNS 查询检查。
- 便携包保留原生构建 `.app` 的内容和执行权限，仅更新应用之外的说明文件。
- Windows 从发布标签的干净源码归档构建，不包含本地备份和查询记录；原有 98 项回归检查作为发布门槛。
- 最终标签：`v1.1.0`。各附件的 SHA-256 随 Release 发布。

## 恢复程序

这是首次公开下载。后续恢复可从已验证的 Release 取回 EXE / `.app`，先退出程序再替换，保留导出的 CSV，不执行数据回滚。

## 仅撤销本次 macOS 与公开文档改动

先保存后续未提交改动并检查冲突，在 DomainDns 仓库内执行：

```powershell
git revert --no-edit df9ef29042bb8894b8352288ad35d49a12d27b08 eb88967 49cc72299ad568de59d3d2a076923d287015dd83 d3fba11b8cb30ec15484c20e1618638bff28ea3e a9fb6fe4efb9790ff594ec36f819bd044c382eb2 d2e5106396da45dd9b3088bff6ae8c9be15fd6ea
```

上述撤销不恢复原始示例域名，不触碰已有 CSV、备份或其他项目。后续有新提交时检查范围与冲突，不要使用 `reset --hard`。
