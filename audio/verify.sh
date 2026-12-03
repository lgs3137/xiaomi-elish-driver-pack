#!/bin/bash
# audio/verify.sh — 校验麦克风采集链路（默认设备；可与播放同时进行）
#
# 检查项：
#   1. 命令/服务/asound.conf 是否就位
#   2. 声卡是否有 MultiMedia2 采集控件（DTB 是否带 mm2-dai-link + q6asm dai@1）
#   3. 采集通路控件是否开启
#   4. 默认设备录音 1 秒 RMS 非静音
#   5. 录音同时播放是否正常（独立 FE）
#
# 用法：./audio/verify.sh [--no-record]
set -u
RECORD=1
[ "${1:-}" = "--no-record" ] && RECORD=0
fail=0
ok() { echo "  OK    $*"; }
bad() { echo "  FAIL  $*"; fail=$((fail + 1)); }
wk() { echo "  WARN  $*"; }

echo "== 麦克风采集检查 =="
for f in elish-mic-setup elish-mic-off elish-mic-record; do
    if command -v "$f" >/dev/null 2>&1; then ok "$f 已安装"; else bad "$f 未安装（先运行 audio/install.sh）"; fi
done
if systemctl cat elish-mic-path.service >/dev/null 2>&1; then
    st=$(systemctl is-active elish-mic-path.service 2>/dev/null || true)
    [ "$st" = active ] && ok "elish-mic-path.service active" || wk "elish-mic-path.service 状态: ${st:-未知}"
else
    wk "elish-mic-path.service 未安装"
fi

if ! command -v amixer >/dev/null 2>&1; then
    bad "缺少 amixer"; echo; echo "结论: 检查失败"; exit 1
fi
if amixer -c 0 controls 2>/dev/null | grep -q "MultiMedia2 Mixer TX_CODEC_DMA_TX_3"; then
    ok "声卡有 MultiMedia2 采集控件（独立 FE）"
    ID=$(amixer -c 0 controls 2>/dev/null | grep "name='MultiMedia2 Mixer TX_CODEC_DMA_TX_3'" | sed 's/numid=\([0-9]*\).*/\1/')
    case "$(amixer -c 0 cget numid=$ID 2>/dev/null | tail -1)" in
        *on*) ok "MultiMedia2 Mixer TX_CODEC_DMA_TX_3 = on" ;;
        *) bad "MultiMedia2 Mixer 未打开（运行 elish-mic-setup）" ;;
    esac
else
    bad "没有 MultiMedia2 采集控件：DTB 缺 mm2-dai-link/q6asm dai@1，或没重启"
fi
for ctl in "TX DEC0 MUX:SWR_MIC" "TX SMIC MUX0:ADC0" "TX_AIF1_CAP Mixer DEC0:on" "ADC1_MIXER:on"; do
    name=${ctl%%:*}; want=${ctl##*:}
    got=$(amixer -c 0 sget "$name" 2>/dev/null | tail -1 | tr -d ' ')
    case "$got" in *"$want"*) ok "$name = $want" ;; *) bad "$name = ${got:-缺失}（期望 $want）" ;; esac
done
# ADC1 SWRSwitch 是 codec 注册 SWR TX 端口的开关，非 root 读不了
if [ "$(id -u)" -eq 0 ]; then
    swid=$(amixer -c 0 controls 2>/dev/null |
        sed -n "s/numid=\([0-9]*\).*name='ADC1 SWRSwitch'.*/\1/p" | head -1)
    if [ -n "$swid" ]; then
        case "$(amixer -c 0 cget numid="$swid" 2>/dev/null | tail -1)" in
            *on*) ok "ADC1 SWRSwitch = on（SWR TX 端口已注册）" ;;
            *) bad "ADC1 SWRSwitch = off（codec 不发数据，运行 elish-mic-setup）" ;;
        esac
    else
        bad "缺少 ADC1 SWRSwitch 控件：内核模块不是带 SWRSwitch 的版本"
    fi
else
    wk "非 root：跳过 ADC1 SWRSwitch 检查（sudo 运行本脚本可检查）"
fi

if [ "$RECORD" = 1 ] && command -v python3 >/dev/null 2>&1; then
    if grep -qs 'capture.pcm' /etc/asound.conf; then ok "/etc/asound.conf 配置了非默认采集设备"; else wk "没有 /etc/asound.conf（默认采集会落到 hw:0,0，与播放冲突）"; fi
    # 同时播放 + 录音，验证独立 FE
    python3 - <<'PY'
import math, struct, wave
w = wave.open("/tmp/elish-verify-tone.wav", "w"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(b"".join(struct.pack("<hh", int(8000*math.sin(2*math.pi*1000*i/48000)),
                                   int(8000*math.sin(2*math.pi*1000*i/48000))) for i in range(48000)))
w.close()
PY
    (aplay -q /tmp/elish-verify-tone.wav >/dev/null 2>&1; echo $? > /tmp/elish-verify-aplay.rc) &
    ap=$!
    sleep 0.3
    arecord -f S16_LE -r 48000 -c 2 -d 1 /tmp/elish-mic-verify.wav >/dev/null 2>&1
    wait $ap 2>/dev/null || true
    out=$(python3 - <<'PY' 2>/dev/null
import math, struct, wave
w = wave.open("/tmp/elish-mic-verify.wav")
d = w.readframes(w.getnframes())
s = struct.unpack("<%dh" % (len(d) // 2), d[:len(d) // 2 * 2])
print("%.1f %d" % (math.sqrt(sum(x*x for x in s) / max(1, len(s))), max(abs(x) for x in s)))
PY
)
    rms=${out%% *}; peak=${out##* }
    if [ -n "$rms" ] && [ "${rms%.*}" -ge 1 ] 2>/dev/null; then ok "录音非静音（rms=$rms peak=$peak）"; else bad "录音为静音或失败（rms=${rms:-?}）"; fi
    rc=$(cat /tmp/elish-verify-aplay.rc 2>/dev/null || echo "?")
    [ "$rc" = 0 ] && ok "录音同时播放正常（独立 FE）" || bad "录音时播放失败（aplay rc=$rc）"
fi

echo
if [ "$fail" -eq 0 ]; then
    echo "结论: 麦克风采集链路正常（采集与播放可同时进行）。"
else
    echo "结论: 有 $fail 项失败。"
    exit 1
fi
