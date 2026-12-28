# 山海 Android 0417 源码快照（Tailscale 已恢复）

此分支包含后续 **0417 源码快照**，不是原始 0415 源码。版本元数据为 `2026.12.25+2026130417`，Android 包名为 `ci.xyz.shanhai.app`。

本快照恢复了 Android 端的 Tailscale 配置入口、状态显示、配置生成及 Concord TSNet 原生库打包路径。源码基线为 FlClash `3bd22c49`、Concord `75f4014f`、prism_ui `c661c804`；已用 Android 目标依赖图确认包含 `concord-mesh` 和 `concord-tsnet`。

## 编译检查

仓库的 GitHub Actions 工作流 `Verify 0417 Tailscale Android rebuild` 仅能手动触发。它会重新编译 ARM64 APK，并在临时 runner 上检查版本、ABI、核心库和 `libconcord_tsnet.so`。工作流不创建 Release、不上传 Actions artifact，也不把新 APK 加入仓库。

主分支已有 APK 未被替换；本分支也未添加新 APK。原 FlClash 项目文档见 [`README_zh_CN.md`](README_zh_CN.md)。