#!/usr/bin/env python3
# wcd938x-build-dtb.py -- 给 elish 联合 DTB 注入 WCD938x 采集节点（麦克风）
#
# 用途
#   把 mainline 内核缺少的 WCD938x / tx-macro / swr2 采集链路写进 pack 里的
#   sm8250-xiaomi-elish-csot.dtb，使 `arecord` 能录到内置麦克风。
#
# 为什么需要这些节点
#   mainline 的 sm8250 DT 只有喇叭（cs35l41）链路；elish 的麦克风接在 WCD938x 上，
#   由 vendor DTBO 可证：qcom,cdc-dmic01/23/45-gpios、wcd938x-codec、tx-macro@3220000。
#   采集 AFE 端口用 TX_CODEC_DMA_TX_3（vendor mixer_paths.xml 的 main-mic 路径用的也是
#   TX_CDC_DMA_TX_3）。
#
# 本脚本做的事（可直接 review）
#   1. 打开 rxmacro/txmacro/swr1/swr2 四个节点（status=okay）。
#   2. 去掉 33c0000.pinctrl 的 clocks/clock-names：该节点在部分启动里会因 q6afecc
#      时钟未就绪而永久 probe 失败，连带 SWR 宏起不来；去掉后由固件默认时钟工作。
#   3. 在 tlmm 下加 gpio32 的复位 pinctrl state（WCD938x reset，默认拉高）。
#   4. 在 swr1/swr2 下加 wcd9380-rx@0,4 / wcd9380-tx@0,3（sdw20217010d00）。
#   5. 加 /wcd938x（qcom,wcd9380-codec）：复位脚、S4A 供电、BOB mic-bias、micbias 1.8V、
#      rx/tx 设备引用。
#   6. /sound 加 qcom,audio-routing 和 wcd-capture-dai-link，并保证子节点顺序
#      mm1 -> speaker -> wcd-capture（顺序决定 component probe 顺序，排错会整卡 -19）。
#
# 不做的事
#   - 不碰喇叭/播放链路（speaker-dai-link、cs35l41 原样保留）。
#   - 不写入任何设备私有二进制/校准数据；本脚本只改通用 DTB 结构。
#
# 用法
#   python3 wcd938x-build-dtb.py <in.dtb> <out.dtb>      # 注入（幂等）
#   python3 wcd938x-build-dtb.py --check <dtb>           # 只校验，打印特征
#   python3 wcd938x-build-dtb.py --print <dtb>           # 打印相关节点，不改文件
import struct
import sys

# ---- 常量（与 DT 无关，全部来自 mainline 绑定/vendor DTBO 证据） ----
TX_CODEC_DMA_TX_3 = 0x78          # q6dsp-lpass-ports.h: TX_CODEC_DMA_TX_3=120
MSM_FRONTEND_DAI_MULTIMEDIA2 = 1  # q6asm-dai.h: MultiMedia2 前端
GPIO_ACTIVE_LOW = 1
MICBIAS_UV = 0x1B7740             # 1800000 uV
BEEP = 0                          # 空属性占位


class Node:
    __slots__ = ("name", "props", "children")

    def __init__(self, name):
        self.name = name
        self.props = []          # [(name, bytes)]
        self.children = []

    def get(self, name):
        for k, v in self.props:
            if k == name:
                return v
        return None

    def set(self, name, val):
        for i, (k, _) in enumerate(self.props):
            if k == name:
                self.props[i] = (name, val)
                return
        self.props.append((name, val))

    def drop(self, name):
        self.props = [(k, v) for k, v in self.props if k != name]

    def child(self, name):
        for c in self.children:
            if c.name == name:
                return c
        return None


def u32(*vals):
    return b"".join(struct.pack(">I", v & 0xFFFFFFFF) for v in vals)


def strval(s):
    return s.encode() + b"\x00"


def parse(data):
    magic, tot, off_s, off_str, off_rsv, ver, lc, cpu, sz_str, sz_s = struct.unpack(">10I", data[:40])
    if magic != 0xD00DFEED:
        raise SystemExit("not a DTB: magic=%08x" % magic)
    strings = data[off_str:off_str + sz_str]
    pos = off_s
    root = None
    stack = []
    while True:
        tok = struct.unpack(">I", data[pos:pos + 4])[0]
        pos += 4
        if tok == 4:
            continue
        if tok == 1:
            end = data.index(b"\x00", pos)
            name = data[pos:end].decode(errors="replace")
            pos = (end + 4) & ~3
            n = Node(name)
            if stack:
                stack[-1].children.append(n)
            else:
                root = n
            stack.append(n)
        elif tok == 2:
            stack.pop()
        elif tok == 3:
            ln, no = struct.unpack(">II", data[pos:pos + 8])
            pos += 8
            val = data[pos:pos + ln]
            pos = (pos + ln + 3) & ~3
            end = strings.index(b"\x00", no)
            stack[-1].props.append((strings[no:end].decode(errors="replace"), val))
        elif tok == 9:
            break
        else:
            raise SystemExit("bad token %d" % tok)
    return root, off_rsv


def index(root):
    out = {}

    def walk(n, path):
        cur = path.rstrip("/") + "/" + n.name if path else "/"
        out[cur] = n
        for c in n.children:
            walk(c, cur)

    walk(root, "")
    return out


def dump(root, off_rsv, src):
    names = {}
    sb = bytearray()

    def name_off(n):
        if n not in names:
            names[n] = len(sb)
            sb.extend(n.encode() + b"\x00")
        return names[n]

    out = bytearray()

    def ser(n):
        out.extend(struct.pack(">I", 1))
        b = n.name.encode() + b"\x00"
        out.extend(b + b"\x00" * ((4 - len(b) % 4) % 4))
        for k, v in n.props:
            out.extend(struct.pack(">III", 3, len(v), name_off(k)))
            out.extend(v + b"\x00" * ((4 - len(v) % 4) % 4))
        for c in n.children:
            ser(c)
        out.extend(struct.pack(">I", 2))

    ser(root)
    out.extend(struct.pack(">I", 9))
    # memreserve: copy original block (terminated by two zero u64)
    i = 0
    while True:
        a, b = struct.unpack(">QQ", src[off_rsv + i:off_rsv + i + 16])
        i += 16
        if a == 0 and b == 0:
            break
    rsv = src[off_rsv:off_rsv + i]
    off_rsv_new = 40
    off_struct_new = (off_rsv_new + len(rsv) + 7) & ~7
    off_strings_new = off_struct_new + len(out)
    blob = bytearray()
    blob += struct.pack(">10I", 0xD00DFEED, 0, off_struct_new, off_strings_new,
                        off_rsv_new, 17, 16, 0, len(sb), len(out))
    blob += rsv
    blob += b"\x00" * (off_struct_new - len(blob))
    blob += out + bytes(sb)
    struct.pack_into(">I", blob, 4, len(blob))
    return bytes(blob)


def max_phandle(nodes):
    m = 0
    for n in nodes.values():
        v = n.get("phandle")
        if v and len(v) >= 4:
            m = max(m, struct.unpack(">I", v[:4])[0])
    return m


def find_regulator(nodes, name):
    for path, n in nodes.items():
        v = n.get("regulator-name")
        if v and v.rstrip(b"\x00").decode(errors="replace") == name:
            ph = n.get("phandle")
            if not ph:
                raise SystemExit("regulator %s 没有 phandle: %s" % (name, path))
            return struct.unpack(">I", ph[:4])[0], path
    raise SystemExit("找不到 regulator-name=%s" % name)


def require(nodes, path):
    if path not in nodes:
        raise SystemExit("DT 里缺节点: %s" % path)
    return nodes[path]


def build(src_bytes, verbose=True):
    root, off_rsv = parse(src_bytes)
    nodes = index(root)

    sound = require(nodes, "/sound")
    tlmm = require(nodes, "/soc@0/pinctrl@f100000")
    lpinctrl = require(nodes, "/soc@0/pinctrl@33c0000")
    rxmacro = require(nodes, "/soc@0/rxmacro@3200000")
    txmacro = require(nodes, "/soc@0/txmacro@3220000")
    swr1 = require(nodes, "/soc@0/soundwire@3210000")
    swr2 = require(nodes, "/soc@0/soundwire@3230000")
    q6afedais = require(nodes, "/soc@0/remoteproc@17300000/glink-edge/apr/service@4/dais")
    q6routing_path = "/soc@0/remoteproc@17300000/glink-edge/apr/service@8/routing"
    q6routing = require(nodes, q6routing_path)

    qasm = None
    for _path, n in nodes.items():
        comp = n.get("compatible")
        if comp and comp.rstrip(b"\x00") == b"qcom,q6asm-dais":
            qasm = n
            break
    if qasm is None:
        raise SystemExit("DT 里缺 qcom,q6asm-dais 节点")
    qasm_ph = struct.unpack(">I", qasm.get("phandle")[:4])[0]
    # q6asm-dai 的 DAI 数量 = dais 节点的子节点数，每个子节点用 reg 指定 FE id。
    # 主线 DTS 只有 dai@0(MultiMedia1)，必须补 dai@1 才能用 MultiMedia2 采集。
    dai1 = qasm.child("dai@1")
    if dai1 is None:
        dai1 = Node("dai@1")
        qasm.children.append(dai1)
    dai1.set("reg", u32(MSM_FRONTEND_DAI_MULTIMEDIA2))

    s4a, s4a_path = find_regulator(nodes, "vreg_s4a_1p8")
    bob, bob_path = find_regulator(nodes, "vreg_bob")
    tlmm_ph = struct.unpack(">I", tlmm.get("phandle")[:4])[0]
    qafe_ph = struct.unpack(">I", q6afedais.get("phandle")[:4])[0]
    qadm_ph = struct.unpack(">I", q6routing.get("phandle")[:4])[0]

    # 已有节点则复用（幂等），否则分配新 phandle
    nxt = max_phandle(nodes) + 1

    def new_ph():
        nonlocal nxt
        v = nxt
        nxt += 1
        return v

    wcd = nodes.get("/wcd938x")
    if wcd is None:
        wcd = Node("wcd938x")
        root.children.append(wcd)
        wcd.set("phandle", u32(new_ph()))
    wcd_ph = struct.unpack(">I", wcd.get("phandle")[:4])[0]

    pin = tlmm.child("wcd938x-reset-default-state")
    if pin is None:
        pin = Node("wcd938x-reset-default-state")
        tlmm.children.append(pin)
        pin.set("phandle", u32(new_ph()))
    pin_ph = struct.unpack(">I", pin.get("phandle")[:4])[0]
    pin.set("pins", strval("gpio32"))
    pin.set("function", strval("gpio"))
    pin.set("drive-strength", u32(16))
    pin.set("output-high", b"")

    def ensure_ph(node):
        v = node.get("phandle")
        if v:
            return struct.unpack(">I", v[:4])[0]
        val = new_ph()
        node.set("phandle", u32(val))
        return val

    swr1_ph = ensure_ph(swr1)
    swr2_ph = ensure_ph(swr2)
    txmacro_ph = ensure_ph(txmacro)

    def ensure_slave(parent, name, reg, prop, mapping, ph_attr):
        n = parent.child(name)
        if n is None:
            n = Node(name)
            parent.children.append(n)
        v = n.get("phandle")
        if v:
            ph = struct.unpack(">I", v[:4])[0]
        else:
            ph = new_ph()
            n.set("phandle", u32(ph))
        n.set("compatible", strval("sdw20217010d00"))
        n.set("reg", u32(*reg))
        if mapping is not None:
            n.set(prop, u32(*mapping))
        else:
            n.drop(prop)   # 与 vendor 一致：不写静态 SWR 端口映射
        return n, ph

    _, wcd_rx_ph = ensure_slave(swr1, "wcd9380-rx@0,4", (0, 4),
                                "qcom,rx-port-mapping", (1, 2, 3, 4, 5), "rx")
    # codec 端口 1..4 -> 主控端口 2..5。不要改成 <1 2 3 4>：
    # swr2 的端口参数数组首位 0xff 是给未使用的主控端口 1 留的占位，
    # 用 <1 2 3 4> 会让 codec 端口 1 落到主控端口 1（offset1=1），录到的全是 0。
    # 实测 2026-12-03 21:45：<2 3 4 5> + 下面四组 ports-* 原值才有数据。
    _, wcd_tx_ph = ensure_slave(swr2, "wcd9380-tx@0,3", (0, 3),
                                "qcom,tx-port-mapping", (2, 3, 4, 5), "tx")

    # 显式写死 swr2 的端口参数（与 mainline sm8250.dtsi 一致），
    # 防止基础 DTB 被手工 fdtput 改坏（删首位 0xff / 左移一位）后又打进镜像。
    swr2.set("qcom,ports-sinterval-low", bytes((0xFF, 0x01, 0x01, 0x03, 0x03)))
    swr2.set("qcom,ports-offset1", bytes((0xFF, 0x01, 0x00, 0x02, 0x00)))
    swr2.set("qcom,ports-offset2", bytes((0xFF, 0x00, 0x00, 0x00, 0x00)))
    swr2.set("qcom,ports-lane-control", bytes((0xFF, 0x00, 0x01, 0x00, 0x01)))

    # -- 节点属性 --
    for n in (rxmacro, txmacro, swr1, swr2):
        n.set("status", strval("okay"))

    lpinctrl.drop("clocks")
    lpinctrl.drop("clock-names")

    wcd.set("compatible", strval("qcom,wcd9380-codec"))
    wcd.set("reset-gpios", u32(tlmm_ph, 32, GPIO_ACTIVE_LOW))
    wcd.set("vdd-buck-supply", u32(s4a))
    wcd.set("vdd-rxtx-supply", u32(s4a))
    wcd.set("vdd-io-supply", u32(s4a))
    wcd.set("vdd-mic-bias-supply", u32(bob))
    for i in (1, 2, 3, 4):
        wcd.set("qcom,micbias%d-microvolt" % i, u32(MICBIAS_UV))
    wcd.set("qcom,rx-device", u32(wcd_rx_ph))
    wcd.set("qcom,tx-device", u32(wcd_tx_ph))
    wcd.set("#sound-dai-cells", u32(1))
    # 与 sm8250-mtp.dts 参考一致：缺这些 MBHC 阈值时 codec probe 只告警，行为不完整
    wcd.set("qcom,mbhc-buttons-vthreshold-microvolt",
            u32(75000, 150000, 237000, 500000, 500000, 500000, 500000, 500000))
    wcd.set("qcom,mbhc-headset-vthreshold-microvolt", u32(1700000))
    wcd.set("qcom,mbhc-headphone-vthreshold-microvolt", u32(50000))
    wcd.set("pinctrl-names", strval("default"))
    wcd.set("pinctrl-0", u32(pin_ph))

    # -- 声卡：routing + capture link --
    # 采集路由：codec ADCn_OUTPUT -> tx-macro "TX SWR_ADCn"，
    # 再由 TX SMIC MUXn(ADCn) -> TX DECn MUX -> TX_AIFn_CAP Mixer 进 ADSP。
    # 2026-12-03 实测：内置麦在 ADC1/AMIC1（SMIC MUX0=ADC0），ADC2/INP3 是空的，
    # 四路都接上只是让 DAPM 能给对应 ADC 上电，实际用哪路由 mixer 选。
    routing = ["AMIC1", "MIC BIAS1", "AMIC2", "MIC BIAS2", "AMIC3", "MIC BIAS3",
               # codec 侧：让 DAPM 真正给 ADC1/ADC2 上电（必须接到流 widget）
               "WCD AIF1 Capture", "ADC1_OUTPUT",
               "WCD AIF1 Capture", "ADC2_OUTPUT",
               # tx-macro 侧：SWR 接收通道 <- codec ADC 输出
               "TX SWR_ADC0", "ADC1_OUTPUT",
               "TX SWR_ADC1", "ADC2_OUTPUT",
               "TX SWR_ADC2", "ADC3_OUTPUT",
               "TX SWR_ADC3", "ADC4_OUTPUT"]
    sound.set("qcom,audio-routing", b"".join(strval(s) for s in routing))

    link = sound.child("wcd-capture-dai-link")
    if link is None:
        link = Node("wcd-capture-dai-link")
        sound.children.append(link)
    link.set("link-name", strval("WCD Capture"))

    def ensure_sub(parent, name, cells):
        n = parent.child(name)
        if n is None:
            n = Node(name)
            parent.children.append(n)
        n.set("sound-dai", u32(*cells))
        return n

    ensure_sub(link, "cpu", (qafe_ph, TX_CODEC_DMA_TX_3))
    ensure_sub(link, "platform", (qadm_ph,))
    ensure_sub(link, "codec", (wcd_ph, 1, swr2_ph, 0, txmacro_ph, 0))

    # MultiMedia2 FE：采集用独立 FE，和播放用的 MultiMedia1 分开
    # （MultiMedia1 是播放/采集共用 FE，打开采集会导致播放 EIO）
    mm2 = sound.child("mm2-dai-link")
    if mm2 is None:
        mm2 = Node("mm2-dai-link")
        sound.children.append(mm2)
    mm2.set("link-name", strval("MultiMedia2"))
    ensure_sub(mm2, "cpu", (qasm_ph, MSM_FRONTEND_DAI_MULTIMEDIA2))

    # probe 顺序：mm1 -> mm2 -> speaker -> 其余（含 wcd-capture）
    first = [sound.child("mm1-dai-link"), sound.child("mm2-dai-link"),
             sound.child("speaker-dai-link")]
    first = [x for x in first if x is not None]
    rest = [c for c in sound.children if c not in first]
    sound.children = first + rest

    out = dump(root, off_rsv, src_bytes)

    if verbose:
        print("wcd938x: s4a=%s(%d) bob=%s(%d)" % (s4a_path, s4a, bob_path, bob))
        print("wcd938x: phandles wcd=%d pin=%d rx=%d tx=%d swr1=%d swr2=%d txmacro=%d" %
              (wcd_ph, pin_ph, wcd_rx_ph, wcd_tx_ph, swr1_ph, swr2_ph, txmacro_ph))
        print("wcd938x: sound order = %s" % [c.name for c in sound.children])
    return out


def check(data):
    root, _ = parse(data)
    nodes = index(root)
    problems = []
    features = {}

    def ok(cond, msg):
        if not cond:
            problems.append(msg)

    ok("/wcd938x" in nodes, "缺 /wcd938x")
    for p in ("/soc@0/rxmacro@3200000", "/soc@0/txmacro@3220000",
              "/soc@0/soundwire@3210000", "/soc@0/soundwire@3230000"):
        n = nodes.get(p)
        ok(n is not None, "缺 %s" % p)
        if n:
            st = n.get("status")
            ok(st is not None and st.rstrip(b"\x00") == b"okay", "%s status != okay" % p)

    swr1 = nodes.get("/soc@0/soundwire@3210000")
    swr2 = nodes.get("/soc@0/soundwire@3230000")
    ok(swr1 is not None and swr1.child("wcd9380-rx@0,4") is not None, "swr1 缺 wcd9380-rx")
    ok(swr2 is not None and swr2.child("wcd9380-tx@0,3") is not None, "swr2 缺 wcd9380-tx")
    if swr2 is not None:
        tx = swr2.child("wcd9380-tx@0,3")
        mp = tx.get("qcom,tx-port-mapping") if tx else None
        ok(mp is not None and struct.unpack(">%dI" % (len(mp) // 4), mp) == (2, 3, 4, 5),
           "swr2 tx-port-mapping 必须是 <2 3 4 5>（现在是 %s）" %
           ("<" + " ".join(str(x) for x in struct.unpack(">%dI" % (len(mp) // 4), mp)) + ">"
            if mp else "缺失"))
        ok(swr2.get("qcom,ports-sinterval-low") == bytes((0xFF, 0x01, 0x01, 0x03, 0x03)),
           "swr2 ports-sinterval-low 被改坏（应为 ff 01 01 03 03）")
        ok(swr2.get("qcom,ports-offset1") == bytes((0xFF, 0x01, 0x00, 0x02, 0x00)),
           "swr2 ports-offset1 被改坏（应为 ff 01 00 02 00）")
        ok(swr2.get("qcom,ports-lane-control") == bytes((0xFF, 0x00, 0x01, 0x00, 0x01)),
           "swr2 ports-lane-control 被改坏（应为 ff 00 01 00 01）")
    lp = nodes.get("/soc@0/pinctrl@33c0000")
    ok(lp is not None and lp.get("clocks") is None, "33c0000.pinctrl 仍带 clocks")
    tlmm = nodes.get("/soc@0/pinctrl@f100000")
    ok(tlmm is not None and tlmm.child("wcd938x-reset-default-state") is not None,
       "tlmm 缺 wcd938x-reset-default-state")
    sound = nodes.get("/sound")
    ok(sound is not None, "缺 /sound")
    if sound:
        order = [c.name for c in sound.children]
        ok(order[:3] == ["mm1-dai-link", "mm2-dai-link", "speaker-dai-link"],
           "sound 子节点顺序不是 mm1,mm2,speaker 开头: %s" % order)
        mm2 = sound.child("mm2-dai-link")
        ok(mm2 is not None, "缺 mm2-dai-link（采集用独立 FE）")
        if mm2:
            cpu = mm2.child("cpu")
            ok(cpu is not None, "mm2-dai-link 缺 cpu")
            if cpu:
                cells = struct.unpack(">%dI" % (len(cpu.get("sound-dai")) // 4),
                                      cpu.get("sound-dai"))
                ok(len(cells) == 2 and cells[1] == MSM_FRONTEND_DAI_MULTIMEDIA2,
                   "mm2-dai-link cpu 不是 MultiMedia2(1): %s" % (cells,))
        for _p, n in nodes.items():
            comp = n.get("compatible")
            if comp and comp.rstrip(b"\x00") == b"qcom,q6asm-dais":
                d1 = n.child("dai@1")
                ok(d1 is not None and d1.get("reg") is not None,
                   "q6asm-dais 缺 dai@1（MultiMedia2 FE）")
        link = sound.child("wcd-capture-dai-link")
        ok(link is not None, "缺 wcd-capture-dai-link")
        if link:
            cpu = link.child("cpu")
            codec = link.child("codec")
            ok(cpu is not None and codec is not None, "capture link 缺 cpu/codec")
            if codec:
                cells = struct.unpack(">%dI" % (len(codec.get("sound-dai")) // 4),
                                      codec.get("sound-dai"))
                ok(1 in cells, "capture link codec 里没有 wcd938x dai 1")
        ok(sound.get("qcom,audio-routing") is not None, "缺 qcom,audio-routing")
        features["sound_order"] = order

    wcd = nodes.get("/wcd938x")
    if wcd:
        features["wcd938x"] = {
            "reset-gpios": wcd.get("reset-gpios").hex() if wcd.get("reset-gpios") else None,
            "dai_cells": struct.unpack(">I", wcd.get("#sound-dai-cells")[:4])[0],
            "micbias1": ("%duV" % struct.unpack(">I", wcd.get("qcom,micbias1-microvolt")[:4])[0])
            if wcd.get("qcom,micbias1-microvolt") else None,
        }
    features["problem_count"] = len(problems)
    return problems, features


def main(argv):
    if len(argv) < 2:
        print(__doc__ if "__doc__" in globals() else "usage: wcd938x-build-dtb.py <in.dtb> <out.dtb> | --check <dtb>", file=sys.stderr)
        return 2
    if argv[1] == "--check":
        data = open(argv[2], "rb").read()
        problems, feats = check(data)
        for p in problems:
            print("FAIL: %s" % p)
        print("features: %r" % (feats,))
        return 0 if not problems else 1
    if argv[1] == "--print":
        data = open(argv[2], "rb").read()
        root, _ = parse(data)
        nodes = index(root)
        for p in ("/wcd938x", "/sound/wcd-capture-dai-link",
                  "/soc@0/soundwire@3230000/wcd9380-tx@0,3"):
            n = nodes.get(p)
            print("== %s: %s" % (p, "present" if n else "MISSING"))
            if n:
                for k, v in n.props:
                    print("   %s = %s" % (k, v.hex()))
        return 0
    if len(argv) < 3:
        print("usage: wcd938x-build-dtb.py <in.dtb> <out.dtb>", file=sys.stderr)
        return 2
    src = open(argv[1], "rb").read()
    out = build(src)
    open(argv[2], "wb").write(out)
    problems, feats = check(out)
    print("written: %s (%d bytes)" % (argv[2], len(out)))
    for p in problems:
        print("FAIL: %s" % p)
    print("features: %r" % (feats,))
    return 0 if not problems else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
