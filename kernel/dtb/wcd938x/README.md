# WCD938x 麦克风采集节点（DTB 注入）

**作用**：给 pack 的联合 DTB 加上 WCD938x / tx-macro / swr2 采集链路，使 `arecord`
能录到内置麦克风（elish 的麦克风挂在 WCD938x 上，mainline 的 sm8250 DT 只有喇叭链路）。

## 证据来源（为什么是这些节点）

- Android `vendor_boot_a` 里基 DT / `dtbo_a` 的 overlay：
  - `wcd938x-codec`、`tx-macro@3220000`、`rx-macro@3200000`
  - `qcom,cdc-dmic01/23/45-gpios`（WCD938x 的 DMIC 时钟/数据线）
  - 供电 fixup：`S4A` → `cdc-vdd-rxtx/vddio/vdd-buck`，`BOB` → `cdc-vdd-mic-bias`
  - 复位 pinctrl：`wcd938x_reset_active/sleep` 用 `gpio32`
- Android `vendor` 分区的 `/etc/mixer_paths.xml`：`main-mic` 路径用
  `TX DEC0 MUX=SWR_MIC`、`TX SMIC MUX0=ADC0`、`TX_AIF1_CAP Mixer DEC0=1`、
  `ADC1_MIXER=1`、`ADC1 Volume=20`，FE 侧是 **`TX_CDC_DMA_TX_3`**。
- mainline 参考：`sm8250-mtp.dts` 的 `wcd-capture-dai-link`（`TX_CODEC_DMA_TX_3` +
  `<&wcd938x 1>, <&swr2 0>, <&txmacro 0>`）。

## 注入内容

`wcd938x-build-dtb.py` 会在联合 DTB 上做（幂等）：

1. `rxmacro@3200000`、`txmacro@3220000`、`soundwire@3210000`、`soundwire@3230000`
   置 `status="okay"`。
2. 去掉 `33c0000.pinctrl` 的 `clocks`/`clock-names`。
   （该节点在部分启动里因 `q6afecc` 时钟未就绪而永久 `-EPROBE_DEFER`，
   连带 SWR 宏起不来；去掉后由固件默认时钟工作。）
3. `pinctrl@f100000` 下加 `wcd938x-reset-default-state`（`gpio32` / `function="gpio"`
   / `drive-strength=16` / `output-high`）。
4. `swr1` 下加 `wcd9380-rx@0,4`，`swr2` 下加 `wcd9380-tx@0,3`
   （`compatible="sdw20217010d00"`，`rx-port-mapping=<1 2 3 4 5>`，
   `tx-port-mapping=<2 3 4 5>`）。**同时把 swr2 的四组端口参数写死为 mainline 原值**：
   `qcom,ports-sinterval-low=[ff 01 01 03 03]`、`qcom,ports-offset1=[ff 01 00 02 00]`、
   `qcom,ports-offset2=[ff 00 00 00 00]`、`qcom,ports-lane-control=[ff 00 01 00 01]`。
   首位的 `0xff` 是给未使用的主控端口 1 留的无效占位，**删掉/左移会让 codec 端口 1
   的 offset1 变成 1，录音全 0**（2026-12-03 实机踩过，见下）。
5. 加 `/wcd938x`（`qcom,wcd9380-codec`）：`reset-gpios=<&tlmm 32 GPIO_ACTIVE_LOW>`、
   `vdd-buck/rxtx/io-supply=<&vreg_s4a_1p8>`、`vdd-mic-bias-supply=<&vreg_bob>`、
   `qcom,micbias1..4-microvolt=<1800000>`、`qcom,rx-device/tx-device`、
   `#sound-dai-cells=<1>`、`pinctrl-0=<&wcd938x-reset-default-state>`。
6. `/sound` 加 `qcom,audio-routing`（AMIC1..3/MIC BIAS1..3 + `WCD AIF1 Capture` ← `ADC1_OUTPUT`）
   和 `wcd-capture-dai-link`（cpu `TX_CODEC_DMA_TX_3`，platform `q6routing`，
   codec `<&wcd938x 1>, <&swr2 0>, <&txmacro 0>`）。
7. **`/sound/mm2-dai-link`（cpu `<&q6asm-dais 1>`）+ q6asm-dais 下 `dai@1`（`reg=<1>`）**：
   给采集一个独立 FE MultiMedia2（`hw:0,1`）。q6asm-dai 的 DAI 数量 = dais 节点子节点数，
   主线只有 `dai@0`（MultiMedia1），不补 `dai@1` 会报
   `MultiMedia2: error getting cpu dai name`（-EINVAL）。
8. `/sound` 子节点顺序固定为 **`mm1` → `mm2` → `speaker` → 其它**（顺序错会让 q6routing
   先于 q6asm 探测，整卡 `-19`）。

不改：`speaker-dai-link`、cs35l41、播放链路。

## 用法

```bash
# 1) 注入（幂等；原地改 pack DTB，首次会备份为 *.pre-wcd938x）
kernel/dtb/wcd938x/wcd938x-apply.sh

# 2) 只校验（不需要 root；设备上也可跑）
python3 kernel/dtb/wcd938x/wcd938x-build-dtb.py --check kernel/dtb/sm8250-xiaomi-elish-csot.dtb

# 3) 设备上完整校验（含传感器/指纹/GNSS 项）
kernel/dtb/verify-combined-dtb.sh /usr/lib/linux-image-$(uname -r)/qcom/sm8250-xiaomi-elish-csot.dtb
```

## 采集还需要 mixer 序列（与 DTB 配套）

DTB 只负责“节点存在/能 probe 到”；真正打开 codec 采集通路需要 mixer 序列。
pack 的 `audio/` 组件会安装 `/usr/local/bin/elish-mic-{setup,off,record}`、
`elish-mic-path.service`（开机打开）和 `/etc/asound.conf`（默认采集 `hw:0,1`），
等价于：

```bash
amixer -c 0 sset "TX DEC0 MUX" SWR_MIC
amixer -c 0 sset "TX SMIC MUX0" ADC0
amixer -c 0 sset "TX_AIF1_CAP Mixer DEC0" on
amixer -c 0 sset "ADC1_MIXER" off; sleep 0.3   # 关→开必须留间隔，否则 ADC 不上电、录到全 0
amixer -c 0 sset "ADC1 Volume" 20
amixer -c 0 sset "ADC1_MIXER" on; sleep 0.3
amixer -c 0 cset numid=<ADC1 SWRSwitch> 1                        # 必须：注册 codec 的 SWR TX 端口
amixer -c 0 cset numid=<MultiMedia2 Mixer TX_CODEC_DMA_TX_3> 1   # 独立 FE，不影响播放
arecord -f S16_LE -r 48000 -c 2 -d 3 /tmp/mic.wav               # 默认设备 = hw:0,1
```

> 内置麦在 **ADC1/AMIC1**（不是 ADC2/INP3）；`ADC1 SWRSwitch` 不打开时
> `active_ports=0`、codec 的 `DPn_ChannelEn=0`，录到的是精确的 0。
> 不要用 `hw:0,0` / MultiMedia1 采集：它与播放共用 FE，会让播放 EIO。

## 注意

- **不要删 swr2 `qcom,ports-*` 的首位 `0xff`、也不要把 `qcom,tx-port-mapping` 改成
  `<1 2 3 4>`**：这会把端口参数整体左移，codec 端口 1 的 `offset1` 从 0 变 1，
  录音全 0（2026-12-03 21:00 踩过，21:45 改回后恢复）。构建脚本已显式写死这 5 项并在
  `--check` 里断言。
- 内置麦在 **ADC1/AMIC1**；`ADC2/INP3`（vendor `front-mic`）在这台机器上是空的，
  不要为了“换一路”把 `TX SMIC MUX0` 改成 ADC1。
- 不要用 `dtc` 反编译再重编来改（phandle 会坏）；本脚本直接在结构块上操作，
  保留原有 property 数据与 strings block。
- 去掉 `33c0000.pinctrl` 的 clocks 是**有意的**：保留它会让部分启动里 SWR 宏
  永远 probe 失败，声卡整体消失。
- 个别启动里 `va_macro` 仍可能因 `q6afecc` 时钟未就绪而 defer，出现
  `--- no soundcards ---` 时重启一次即可（这是启动时序问题，与麦克风节点无关）。
