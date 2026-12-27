#!/usr/bin/env bash
# 双栈三网去回程测试
# 去程: Globalping 国内探针 (桂林电信 AS4134 / 上海联通 AS4837 / 广州移动 AS9808)
#       对本机 IPv4 / IPv6 做 traceroute
# 回程: 本机 ping + mtr/traceroute 到广州三网锚点 (NextTrace 维护)
# 只读测试: 不安装软件, 不改配置/防火墙/sysctl/qdisc, 不重启服务
# 输出中本机 IP 已打码; 注意去程需要把本机完整 IP 发给 Globalping API
#
# 用法:
#   ./route-test.sh              # 双栈去+回全测 (约 2-3 分钟)
#   ./route-test.sh --ipv6-only  # 只测 IPv6
#   ./route-test.sh --ipv4-only  # 只测 IPv4
#   ./route-test.sh --go-only    # 只测去程
#   ./route-test.sh --return-only# 只测回程
# 保存结果: ./route-test.sh | tee result.txt
set -u

STACKS="4 6"
DO_GO=1
DO_RETURN=1
for arg in "$@"; do
  case "$arg" in
    --ipv4-only) STACKS="4" ;;
    --ipv6-only) STACKS="6" ;;
    --go-only) DO_RETURN=0 ;;
    --return-only) DO_GO=0 ;;
    -h|--help) grep '^#[^!]' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "未知参数: $arg (用 --help 看用法)" >&2; exit 1 ;;
  esac
done

command -v python3 >/dev/null 2>&1 || { echo "缺 python3, 脚本无法运行" >&2; exit 1; }
command -v ip >/dev/null 2>&1 || { echo "缺 ip 命令 (iproute2), 脚本无法运行" >&2; exit 1; }

echo "=== host ==="
hostname
date

if [ "$DO_GO" = 1 ]; then
STACKS="$STACKS" python3 - <<'PY'
import json, os, re, subprocess, time, urllib.request, urllib.error

def src(fam, dst):
    out = subprocess.check_output(["ip", fam, "route", "get", dst], text=True)
    return re.search(r"src (\S+)", out).group(1)

targets = []
for s in os.environ.get("STACKS", "4 6").split():
    try:
        if s == "4":
            v4 = src("-4", "211.136.192.6")
            targets.append(("IPv4", v4, ".".join(v4.split(".")[:2]) + ".*.*"))
        else:
            v6 = src("-6", "2409:8088::a")
            targets.append(("IPv6", v6, ":".join(v6.split(":")[:3]) + ":****"))
    except Exception as e:
        print(f"\n=== IPv{s} 本机地址获取失败, 跳过: {e} ===")

locs = [{"country": "CN", "city": "Guilin", "asn": 4134, "limit": 1},
        {"country": "CN", "city": "Shanghai", "asn": 4837, "limit": 1},
        {"country": "CN", "city": "Guangzhou", "asn": 9808, "limit": 1}]

for name, target, masked in targets:
    print(f"\n=== 去程 {name} Globalping 三网探针 -> 本机 {masked} ===")
    body = {"type": "traceroute", "target": target, "locations": locs}
    req = urllib.request.Request("https://api.globalping.io/v1/measurements",
        data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            created = json.load(r)
    except urllib.error.HTTPError as e:
        print("Globalping 创建失败", e.code, e.read().decode())
        continue
    except Exception as e:
        print("Globalping 请求失败:", e)
        continue
    mid = created["id"]
    print("measurement", mid)
    data = {"status": "unknown", "results": []}
    for _ in range(60):
        time.sleep(2)
        try:
            with urllib.request.urlopen(
                    f"https://api.globalping.io/v1/measurements/{mid}", timeout=30) as r:
                data = json.load(r)
        except Exception as e:
            print("Globalping 查询失败:", e)
            break
        if data["status"] != "in-progress":
            break
    print("status", data["status"])
    for item in data.get("results", []):
        p, res = item["probe"], item["result"]
        print(f"\n--- {name} {p['city']} AS{p['asn']} {p['network']} {res['status']} ---")
        print((res.get("rawOutput") or str(res)).replace(target, masked))
PY
fi

if [ "$DO_RETURN" = 1 ]; then
echo
echo "=== 回程 本机 -> 广州三网锚点 ==="
for spec in \
  "4 电信 ipv4.can-4134.endpoint.nxtrace.org" \
  "4 联通 ipv4.can-4837.endpoint.nxtrace.org" \
  "4 移动 ipv4.can-9808.endpoint.nxtrace.org" \
  "6 电信 ipv6.can-4134.endpoint.nxtrace.org" \
  "6 联通 ipv6.can-4837.endpoint.nxtrace.org" \
  "6 移动 ipv6.can-9808.endpoint.nxtrace.org"; do
  set -- $spec
  case " $STACKS " in *" $1 "*) ;; *) continue ;; esac
  echo
  echo "--- IPv$1 $2 $3 ---"
  ping -$1 -c 10 -W 2 "$3" || true
  if command -v mtr >/dev/null 2>&1; then
    mtr -$1 -r -c 10 "$3" || true
  elif command -v traceroute >/dev/null 2>&1; then
    traceroute -$1 -w 2 -q 2 -m 30 "$3" || true
  else
    echo "没有 mtr/traceroute, 跳过逐跳 (不自动安装)"
  fi
done
fi

echo
echo "=== 完成 ==="
echo "判读提醒: 去程 traceroute 总延迟是往返值, 不是单程;"
echo "锚点 ping 100% 丢包多为 ICMP 过滤, 看 mtr 末可见跳; ICMP 丢包不等于 TCP 丢包。"
