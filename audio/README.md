# audio — 内置麦克风采集（WCD938x，独立 FE MultiMedia2）

给 elish 打开内置麦克风：**DTB 负责 WCD938x 采集链路**（`kernel/dtb/wcd938x/`），
本组件负责打开 codec 采集通路，并让采集走**独立的 FE MultiMedia2**，
因此**录音和播放可以同时进行**，不需要手动开关。

**两代系统都适用**（Armbian noble 与 Debian 13 trixie）：两者都用 ALSA 默认设备，
`/etc/asound.conf` 的 `type asym`（playback `hw:0,0` / capture `hw:0,1`）在两代上都生效；
PipeWire/ PulseAudio 兼容层最终也走 ALSA 默认设备。唯一差异是用户态包版本，
组件不依赖特定版本的 PipeWire/UCM。

## 组成

| 文件 | 作用 |
|---|---|
| `elish-mic-setup` | 打开采集通路：`TX DEC0 MUX=SWR_MIC`、`TX SMIC MUX0=ADC0`、`TX_AIF1_CAP Mixer DEC0=1`、`ADC1_MIXER` 关→开（0.3s 间隔）、**`ADC1 SWRSwitch=1`（注册 SWR TX 端口）**、`MultiMedia2 Mixer TX_CODEC_DMA_TX_3=1` |
| `elish-mic-off` | 关闭采集通路（隐私/省电；**不影响播放**） |
| `elish-mic-record` | 录音包装器（用默认设备；通常不需要，直接 `arecord` 即可） |
| `systemd/elish-mic-path.service` | 开机应用一次 `elish-mic-setup`（声卡晚到时自动等待） |
| `elish-sound-recover` + `systemd/elish-sound-recover.service` | 启动时序兜底：开机 30s 内没有声卡时先重新触发 probe，仍失败按策略自动重启（可配置） |
| `default/elish-sound-recover` | 兜底配置：`WAIT_SEC` / `AUTO_REBOOT` / `MIN_INTERVAL_MIN` |
| `asound.conf` | 默认 PCM：播放 `hw:0,0` / 采集 `hw:0,1`（`type asym`） |
| `install.sh` / `uninstall.sh` / `verify.sh` | 安装 / 卸载 / 校验（含同时播放+录音测试） |

## 为什么需要 MultiMedia2

elish 的 `MultiMedia1`（`hw:0,0`）是播放/采集共用的 FE：一旦把采集 FE mixer
（`MultiMedia1 Mixer TX_CODEC_DMA_TX_3`）打开，播放就会 EIO。
DTB 里加了 `mm2-dai-link`（q6asm `dai@1` = MultiMedia2），采集改走 `hw:0,1`，
播放仍在 `hw:0,0`，两者互不干扰。

## 安装与使用

```bash
sudo ./install.sh --with-audio        # 或只装麦克风：sudo ./audio/install.sh
arecord -f S16_LE -r 48000 -c 2 -d 5 /tmp/mic.wav   # 默认设备已指向 hw:0,1
./audio/verify.sh                     # 校验（同时播放 + 录音）
sudo ./audio/uninstall.sh             # 卸载（不动 DTB/内核）
```

开机后采集通路已由 `elish-mic-path.service` 打开，录音应用直接可用
（PipeWire/ALSA 默认设备即可；也单独暴露 `hw:0,1`）。

## mixer 序列（ADC1/AMIC1，2026-12-03 实机验证）

```bash
amixer -c 0 sset "TX DEC0 MUX" SWR_MIC
amixer -c 0 sset "TX SMIC MUX0" ADC0
amixer -c 0 sset "TX_AIF1_CAP Mixer DEC0" on
amixer -c 0 sset "ADC1_MIXER" off; sleep 0.3
amixer -c 0 sset "ADC1 Volume" 20
amixer -c 0 sset "ADC1_MIXER" on;  sleep 0.3
amixer -c 0 cset numid=<ADC1 SWRSwitch> 1                    # 必须：注册 SWR TX 端口
amixer -c 0 cset numid=<MultiMedia2 Mixer TX_CODEC_DMA_TX_3> 1
```

要点（实机验证）：

- **必须打开 `ADC1 SWRSwitch`**：它是 codec 注册 SWR TX 端口的唯一入口。
  不打开时 `wcd938x_sdw_hw_params` 里 `active_ports=0`、codec 的 `DPn_ChannelEn=0`，
  录音全是精确的 0（只有起始瞬态），DAPM/MIC BIAS 看起来都正常也救不回来。
- 内置麦在 **ADC1/AMIC1**（`TX SMIC MUX0=ADC0`），不在 ADC2/INP3：
  ADC2 那一路全程 rms≈12，对着平板说话也不变（vendor 的 `front-mic` 不适用这台机器）。
- `ADC1_MIXER` 关→开之间必须留 ~0.3s，否则 codec ADC 不上电、录到全 0；
- swr2 的 `qcom,ports-*` 首位 `0xff` 与 `qcom,tx-port-mapping=<2 3 4 5>` 不能改
  （见 `kernel/dtb/wcd938x/README.md`），改了 offset1 会从 0 变 1，同样录到全 0；
- **不要**用 `hw:0,0` / MultiMedia1 采集：那会占住播放 FE（播放 EIO）；
  `/etc/asound.conf` 已把默认采集指向 `hw:0,1`。

## 隐私 / 省电

开机后采集通路默认开启（麦克风待命）。不需要时：

```bash
elish-mic-off        # 关闭采集通路，播放不受影响
elish-mic-setup      # 需要时再打开（或 systemctl restart elish-mic-path）
```

## 启动时序兜底（偶发无声卡）

个别启动里 ADSP/APR 服务（`service@4/7`）晚到，`va_macro` 拿不到 `q6afecc` 时钟，
deferred probe 卡住不再重试，整卡不出现（`--- no soundcards ---`，重启可恢复）。
`elish-sound-recover.service` 在开机 30s 后检查 `/proc/asound/card0`：
先重新触发 macro/声卡 probe（`drivers_probe`，不碰 soundwire 以免 probe 卡总线），
仍失败则按 `/etc/default/elish-sound-recover` 自动重启（默认开，15 分钟内不重复），
日志 `/var/log/elish-sound-recover.log`。

```bash
sudo /usr/local/sbin/elish-sound-recover     # 手动跑一次
# 只记录不重启：把 /etc/default/elish-sound-recover 的 AUTO_REBOOT 改成 0
```

## 排错

- `--- no soundcards ---`：个别启动里 `va_macro` 因 `q6afecc` 时钟未就绪而 defer，
  重启一次即可。
- 声卡没有 `MultiMedia2 Mixer` 控件：DTB 缺 `mm2-dai-link` / q6asm `dai@1`，或没重启。
- 录音全 0：
  1) `sudo amixer -c 0 sget "ADC1 SWRSwitch"` 必须是 `on`（这是注册 SWR TX 端口的开关；非 root 读不了）；
  2) `elish-mic-setup` 必须是带 `ADC1 SWRSwitch` 与 0.3s 间隔的版本；
  3) DTB 的 swr2 `ports-*` / `tx-port-mapping=<2 3 4 5>` 没被改（`python3 kernel/dtb/wcd938x/wcd938x-build-dtb.py --check <dtb>`）。
- 播放没声：确认没在用 `hw:0,0` 采集（用默认设备即可）；必要时 `/usr/local/sbin/elish-audio-mixer`。
