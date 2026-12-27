# allplay-tesla 免笔记本 U 盘引导发布源

这是由 `ddwq217/allplay-tesla-usb` 发布的 `XiaoMiku01/allplay-tesla` U 盘自动部署文件。U 盘只在整盘 `N-2`
扇区保存一条启动命令；车机拔出 U 盘时由 `udev REMOVE_CMD` 以 UID 0 在后台执行，
从 GitHub 拉取引导脚本，不需要电脑、反向 SSH 或 Tailscale。

当前发布包由上游提交 `3428ca643a74dc658404d95da846c8c878656fc7`（2026-12-27）构建，
包含全屏/设置/调试框同步闪烁修复、固定窗口大小开关、前撞与方向盘预警自动收窄、
升级后插件刷新、TCU 蓝牙重连及唤醒热点恢复等上游更新。

## 适用条件

- 仅打包并验证了 **AMD / CN / 2026.26.200.11** 这一套默认指纹配置，未从实车取得
  Build ID 进行二次适配。
- 车机仍存在 `20-mounterd-blkid-import.rules` + `50-udev-default.rules` 的
  `REMOVE_CMD` 路径，并且车机联网可访问 `raw.githubusercontent.com`。
- U 盘为 512 字节逻辑扇区、MBR、exFAT，分区结束后至少留出两个未分配扇区。
- 不包含 MFi 私钥/证书；车机应使用自带 MFi 芯片，否则需在有授权身份文件后重新打包。

## 车机上发生什么

1. U 盘拔出后，`REMOVE_CMD` 后台启动 `/tmp/allplay-boot.out`，拉取
   `bootstrap.sh` 并执行。
2. `bootstrap.sh` 只读取 `/run/service/qtcar/qtcar.pid` 与 `/proc/<pid>/maps`，
   用 `od`/`awk` 解析实际映射的三个 GNU Build ID；任一不匹配就在改动系统前退出。
3. 从本仓库下载 `packages/allplay-tesla-deploy.tar.gz`，校验脚本内固定的 SHA-256。
4. 解压到 `/tmp/allplay-tesla`，执行 `sv restart qtcar`，再运行
   `/tmp/allplay-tesla/restart_media.sh`，请求蓝牙和热点打开。
5. 等待并核对 `input peers registered`、`vehicle inputs two-way link ready`、
   `launcher injected into QtCar pid=...`、`QtCar factory AppArmor restored and verified`，
   并将结果写入 `/home/tesla/allplay-usb-status.txt` 和
   `/tmp/allplay-usb-bootstrap.log`。

回退方式与指南一致：重启车机清除 `/tmp/allplay-tesla` 和临时 bind mount。

## 文件

- `bootstrap.sh`：车机 root 执行的引导/校验/安装脚本。
- `packages/allplay-tesla-deploy.tar.gz`：`cmake --install` 生成的完整安装树。
- `SHA256SUMS`：引导脚本和发布归档校验值。
- `trigger-command.txt`：写入 U 盘 `N-2` 扇区的 197 字节 `REMOVE_CMD`。
- `make_trigger.py`：生成上述命令并检查 474 字节上限。

## 复现构建

在 x86-64 Ubuntu 24.04 环境中安装 `Dockerfile` 所列依赖，使用 Qt 4.8.7 头文件和
FFmpeg 6.1.5 静态 `libavformat.a`，然后执行：

```sh
./scripts/build-ffmpeg.sh --jobs 8
export QT4_INCLUDE=/path/to/qt-4.8.7/include
./scripts/build.sh --jobs 8
rm -rf dist/allplay-tesla
cmake --install build/release --prefix dist/allplay-tesla
tar -C dist -czf allplay-tesla-deploy.tar.gz allplay-tesla
```

本次构建的发布归档 SHA-256 为
`d39dab27e7dd36128ae02a2845e5ec94613a78593dd403f3c3a7f6cc372520a4`。
