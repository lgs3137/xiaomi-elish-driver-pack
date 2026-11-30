# venus — Qualcomm Venus VA-API 硬件编解码（可选，默认不装）

通过 [scx110a/qcom-va-driver-venus](https://github.com/scx110a/qcom-va-driver-venus)
（v1.1.2，MIT）提供的 VA-API 驱动，复用 mainline Venus 的 V4L2 stateful M2M，
给 Firefox / mpv / Chromium / FFmpeg(VA-API) 等 libva 应用做 H.264/HEVC/VP9 硬件解码、
H.264/HEVC/VP8 编码。**源码不随本包**：安装器在运行时从该 GitHub repo 的 release 下载
arm64 `.deb`（或 `--from-source` 时 clone 后构建）。

## 支持

| 编解码器 | 解码 | 编码 |
|---|---|---|
| H.264 / AVC | Constrained Baseline, Main, High（8-bit） | 同左（8-bit） |
| H.265 / HEVC | Main（8-bit）, Main10（10-bit） | Main（8-bit） |
| VP9 | Profile 0, 2（8/10-bit） | — |
| VP8 | Version 0.3（8-bit） | Version 0.3（8-bit） |

仅逐行 4:2:0；无 VPP（不支持缩放/去隔行/色彩转换）；不支持 AV1、MPEG-2。
VP9 在 mainline Venus 上仍有已知兼容性问题，用前先实测。

## 前置条件

- 内核 `CONFIG_VIDEO_QCOM_VENUS=m`（本包 `kernel/config-used-6.18.44` 已包含）；
- 固件 `/lib/firmware/qcom/venus-5.2/`（本机已装）；
- `/dev/video-dec*` / `/dev/video-enc*`（节点号每次启动可能变化，按 sysfs 名
  `qcom-venus-decoder` / `qcom-venus-encoder` 查找，不要硬编码）。

## 安装

一键安装器（可选；默认不装）：

```bash
sudo ./install.sh --with-venus --yes
```

单独安装：

```bash
sudo ./venus/install.sh              # 下载 release v1.1.2 的 arm64 .deb 并 apt 安装
sudo ./venus/install.sh --from-source   # git clone + meson/ninja 构建（需要构建依赖）
sudo ./venus/install.sh --dry-run       # 只打印将做什么
sudo ./venus/install.sh --no-deps       # 用 dpkg -i，不自动装依赖
sudo ./venus/install.sh --force         # 已安装也重装
sudo ./venus/install.sh --ref v1.1.2 --deb-ver 1.1.2-1   # 指定 release/包版本
```

默认下载地址：
`https://github.com/scx110a/qcom-va-driver-venus/releases/download/v1.1.2/qcom-va-driver_1.1.2-1_arm64.deb`
（需要代理时先设置 `https_proxy`；下载失败可改用 `--from-source`）。

## 验证

```bash
vainfo
```

应显示 `Qualcomm Venus V4L2 stateful VA-API backend`，并列出 H.264/HEVC/VP9 的
`VAEntrypointVLD` 与 H.264/HEVC 的 `VAEntrypointEncSlice`。

也可跑组件自检：

```bash
./venus/verify.sh
```

## 使用

- **Firefox**：`about:config` 设 `media.ffmpeg.vaapi.enabled=true`（repo 里的
  `firefox-user.js` 就是这一行）；重启后 `about:support` → 媒体 → 硬件视频解码应为启用。
- **mpv**：`mpv --hwdec=vaapi file.mkv`，状态栏应显示 `vaapi[nv12]`。
- **FFmpeg**：用 VA-API，例如
  `ffmpeg -hwaccel vaapi -hwaccel_output_format vaapi -i in.mp4 -c:v h264_vaapi out.mp4`。
  **不要用 FFmpeg 的 `h264_v4l2m2m`/`hevc_v4l2m2m`**——本机 mainline Venus 下会
  `VIDIOC_G_FMT` 失败（repo README 的实测结论）。
- **GStreamer**：`v4l2h264dec` / `v4l2h265dec`（stateful 解码）；VA-API 插件走 libva，
  与本驱动配合。

## 卸载

```bash
sudo ./venus/uninstall.sh          # dpkg 安装的包会 apt remove
# 或：sudo apt remove qcom-va-driver
```

如果之前是 `--from-source` / 手动 `ninja install` 的，卸载器会提示手动删除
`/usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so`。

## 说明

- 本组件只放安装/卸载/自检脚本与本文档，不包含上游源码或 `.deb`；安装时从
  GitHub release/仓库获取。
- 上游衍生自 [radxa-pkg/qcom-va-driver](https://github.com/radxa-pkg/qcom-va-driver)
  1.1.1，针对 SM8250 Venus 做了适配并新增 VP8 编解码；许可证 MIT。
