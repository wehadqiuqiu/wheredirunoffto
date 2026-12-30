#!/usr/bin/env python3
"""固定样例回归: 线路判定 / 总延迟 / 打码。用法: python3 tests/regression.py"""
import html, ipaddress, json, os, re, shutil, subprocess, sys, time, urllib.request

src = open(os.path.join(os.path.dirname(__file__), "..", "route-test.sh"), encoding="utf-8").read()
# 抽第二段 Python 里的判定函数 (PREFIXES .. quality), 不拆文件也能测
ns = {**globals(), "ASN_MAP": {}}
exec(src[src.index("# 常见骨干"):src.index("ret_rows = []")], ns)
exec(src[src.index("def quality("):src.index("try:\n    notes =")], ns)
label, quality, segments, last_rtt = ns["label"], ns["quality"], ns["segments"], ns["last_rtt"]

# 59.43 段: ip-api 查回 AS4134 (CT-163) 也必须判 CN2
ns["ASN_MAP"] = {"59.43.1.1": "CT-163"}
assert label("59.43.1.1") == "CN2", label("59.43.1.1")
assert quality([("CN2", 50.0)], 50.0) == "精品 CN2 GIA"
assert quality([("CN2", 50.0), ("CT-163", 90.0)], 90.0) == "优质 CN2 GT"
# HE 精确匹配: SHENZHEN TENCENT 不能误判绕路
assert quality([("SHENZHEN TENCENT", 200.0)], 200.0) != "疑似绕路 HE"
assert quality([("HE", 200.0)], 200.0) == "疑似绕路 HE"
# 总延迟 = 末跳 RTT (含打码终点 / 未达终点的全打码末跳)
assert last_rtt([{"ip": "59.43.1.1", "rtt": 90}, {"ip": "45.192.*.*", "rtt": 180}]) == 180
assert last_rtt([{"ip": "59.43.1.1", "rtt": 90}, {"ip": "*.*.*.*", "rtt": 180}]) == 180
assert last_rtt([{"ip": "59.43.1.1", "rtt": None}]) is None
# 终点段保留, 全打码跳不算段
segs = segments([{"ip": "59.43.1.1", "rtt": 90}, {"ip": "45.192.*.*", "rtt": 180}])
assert segs[-1][1] == 180, segs
assert segments([{"ip": "*.*.*.*", "rtt": 180}]) == []

# 回程前三跳打码: 抽 awk 程序实跑 (mawk 优先, 它对区间量词会 panic)
m = re.search(r"mask_first_hops\(\) \{\n.*?awk '([^']+)'", src, re.S)
assert m, "找不到 mask_first_hops"
sample = "  1.|-- 45.192.1.2  0.0%\n  2.|-- 2602:f3f2:c2::1  1.0\n  4.|-- 59.43.1.1  3.0\n"
mawk = shutil.which("mawk")
if not mawk:
    print("skip: 无 mawk, 回程打码的 mawk 回归未跑 (装 mawk 后再测)")
else:
    out = subprocess.run([mawk, m.group(1)], input=sample, capture_output=True, text=True)
    assert out.returncode == 0, out.stderr
    assert "45.192" not in out.stdout and "2602" not in out.stdout, out.stdout
    assert "59.43.1.1" in out.stdout, out.stdout
print("regression ok")
