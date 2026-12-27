#!/usr/bin/env bash
# 双栈三网去回程测试
# 去程: Globalping 国内探针 对本机 IPv4 / IPv6 做 traceroute
#       默认 5 个常见地区: 北京 / 上海 / 广州 / 武汉 / 重庆
#       每地区自动从当前在线探针里挑三网 (电信/联通/移动) 家宽探针, 最多 2 个
# 回程: 本机 ping + mtr/traceroute 到三网锚点 (NextTrace 维护, 默认广州, 可选北京/上海)
# 只读测试: 不安装软件, 不改配置/防火墙/sysctl/qdisc, 不重启服务
# 输出中本机 IP 已打码; 注意去程需要把本机完整 IP 发给 Globalping API
#
# 用法:
#   ./route-test.sh                    # 默认自动: 双栈机器测双栈, 单栈机器只测有的那栈
#   ./route-test.sh --stack dual       # 强制双栈 (缺哪栈就报错跳过哪栈)
#   ./route-test.sh --stack 6          # 只测 IPv6 (同 --ipv6-only)
#   ./route-test.sh --stack 4          # 只测 IPv4 (同 --ipv4-only)
#   ./route-test.sh --go-only          # 只测去程
#   ./route-test.sh --return-only      # 只测回程
#   ./route-test.sh --regions 北京,上海,成都
#                                      # 自定义地区 (中英文都行, 逗号分隔)
#   ./route-test.sh --probes Beijing:9808,Shanghai:4837,Chongqing:4134
#                                      # 自定义探针 (城市:ASN, 逗号分隔, 优先级最高)
#   ./route-test.sh --return-cities pek,sha,can
#                                      # 回程锚点城市: pek北京 sha上海 can广州 (默认 can)
#   ./route-test.sh --target4 203.0.113.10 --target6 2001:db8::1
#                                      # NAT/多IP 时手动指定去程目标 (默认自动取本机公网IP)
#   ./route-test.sh --list-probes      # 列出当前国内三网可用探针
#   ./route-test.sh --dry-run          # 只打印将选用的探针, 不发测量
# 环境变量: ROUTE_TEST_REGIONS / ROUTE_TEST_PROBES / ROUTE_TEST_RETURN_CITIES (参数优先)
# 保存结果: ./route-test.sh | tee result.txt
set -u

STACK_MODE="auto"
STACKS="4 6"
DO_GO=1
DO_RETURN=1
REGIONS="${ROUTE_TEST_REGIONS:-Beijing,Shanghai,Guangzhou,Wuhan,Chongqing}"
PROBES="${ROUTE_TEST_PROBES:-}"
RETURN_CITIES="${ROUTE_TEST_RETURN_CITIES:-can}"
TARGET4=""
TARGET6=""
LIST_PROBES=0
DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --ipv4-only) STACK_MODE="4" ;;
    --ipv6-only) STACK_MODE="6" ;;
    --stack) shift; [ $# -gt 0 ] || { echo "--stack 缺值 (auto/dual/4/6)" >&2; exit 1; }; STACK_MODE="$1" ;;
    --stack=*) STACK_MODE="${1#--stack=}" ;;
    --go-only) DO_RETURN=0 ;;
    --return-only) DO_GO=0 ;;
    --regions) shift; [ $# -gt 0 ] || { echo "--regions 缺值" >&2; exit 1; }; REGIONS="$1" ;;
    --regions=*) REGIONS="${1#--regions=}" ;;
    --probes) shift; [ $# -gt 0 ] || { echo "--probes 缺值" >&2; exit 1; }; PROBES="$1" ;;
    --probes=*) PROBES="${1#--probes=}" ;;
    --return-cities) shift; [ $# -gt 0 ] || { echo "--return-cities 缺值" >&2; exit 1; }; RETURN_CITIES="$1" ;;
    --return-cities=*) RETURN_CITIES="${1#--return-cities=}" ;;
    --target4) shift; [ $# -gt 0 ] || { echo "--target4 缺值" >&2; exit 1; }; TARGET4="$1" ;;
    --target4=*) TARGET4="${1#--target4=}" ;;
    --target6) shift; [ $# -gt 0 ] || { echo "--target6 缺值" >&2; exit 1; }; TARGET6="$1" ;;
    --target6=*) TARGET6="${1#--target6=}" ;;
    --list-probes) LIST_PROBES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) grep '^#[^!]' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "未知参数: $1 (用 --help 看用法)" >&2; exit 1 ;;
  esac
  shift
done

case "$STACK_MODE" in
  auto)
    STACKS=""
    if command -v ip >/dev/null 2>&1; then
      ip -4 route get 1.1.1.1 >/dev/null 2>&1 && STACKS="$STACKS 4"
      ip -6 route get 2606:4700:4700::1111 >/dev/null 2>&1 && STACKS="$STACKS 6"
      STACKS="${STACKS# }"
    fi
    [ -n "$STACKS" ] || STACKS="4 6"
    ;;
  dual) STACKS="4 6" ;;
  4|6) STACKS="$STACK_MODE" ;;
  *) echo "--stack 只接受 auto/dual/4/6, 收到: $STACK_MODE" >&2; exit 1 ;;
esac

command -v python3 >/dev/null 2>&1 || { echo "缺 python3, 脚本无法运行" >&2; exit 1; }
if [ "$LIST_PROBES" = 0 ] && [ "$DRY_RUN" = 0 ] && [ "$DO_GO" = 1 ] \
   && [ -z "$TARGET4" ] && [ -z "$TARGET6" ]; then
  command -v ip >/dev/null 2>&1 || { echo "缺 ip 命令 (iproute2), 无法自动取本机 IP; 可用 --target4/--target6 指定" >&2; exit 1; }
fi

echo "=== route-test ==="
date
echo "协议栈: $STACK_MODE -> IPv$(echo "$STACKS" | sed 's/ / + IPv/g')"

if [ "$DO_GO" = 1 ] || [ "$LIST_PROBES" = 1 ]; then
STACKS="$STACKS" REGIONS="$REGIONS" PROBES="$PROBES" TARGET4="$TARGET4" TARGET6="$TARGET6" \
LIST_PROBES="$LIST_PROBES" DRY_RUN="$DRY_RUN" python3 - <<'PY'
import ipaddress, json, os, re, subprocess, time, urllib.request, urllib.error

## 三网 ASN (骨干 + 省网); 机房/云厂商探针不在内, datacenter 标签的也排除
CARRIERS = [
    ("电信", {4134, 4809, 58466}),
    ("联通", {4837, 9929, 4808, 17621}),
    ("移动", {9808, 24445} | set(range(56040, 56049))),
]
ALIASES = {"北京": "Beijing", "上海": "Shanghai", "广州": "Guangzhou",
           "深圳": "Shenzhen", "武汉": "Wuhan", "重庆": "Chongqing",
           "成都": "Chengdu", "杭州": "Hangzhou", "西安": "Xi'an",
           "长沙": "Changsha", "昆明": "Kunming", "南宁": "Nanning",
           "桂林": "Guilin", "东莞": "Dongguan", "宁波": "Ningbo",
           "郑州": "Zhengzhou", "济南": "Jinan", "南京": "Nanjing",
           "天津": "Tianjin", "青岛": "Qingdao", "厦门": "Xiamen",
           "福州": "Fuzhou", "合肥": "Hefei", "苏州": "Suzhou"}

def carrier_of(asn):
    for name, asns in CARRIERS:
        if asn in asns:
            return name
    return None

def fetch_probes():
    with urllib.request.urlopen("https://api.globalping.io/v1/probes", timeout=30) as r:
        probes = json.load(r)
    out = []
    for p in probes:
        loc = p.get("location", {})
        if loc.get("country") != "CN":
            continue
        carrier = carrier_of(loc.get("asn"))
        if not carrier:
            continue
        if "datacenter-network" in (p.get("tags") or []):
            continue
        out.append({"city": loc.get("city"), "asn": loc.get("asn"),
                    "network": loc.get("network"), "carrier": carrier})
    return out

def parse_custom(spec):
    locs = []
    for part in spec.split(","):
        part = part.strip()
        if not part:
            continue
        city, _, asn = part.partition(":")
        city = ALIASES.get(city.strip(), city.strip())
        if not city or not asn.strip().isdigit():
            print(f"探针格式不对: {part} (应为 城市:ASN, 如 Beijing:9808)")
            continue
        locs.append({"country": "CN", "city": city, "asn": int(asn), "limit": 1})
    return locs

def select_by_regions(regions, probes):
    locs = []
    for region in regions:
        city = ALIASES.get(region, region)
        pref = [4134, 4837, 9808, 9929, 4809, 4808, 17621]
        here = sorted((p for p in probes if p["city"] and p["city"].lower() == city.lower()),
                      key=lambda p: pref.index(p["asn"]) if p["asn"] in pref else 99)
        if not here:
            print(f"地区 {region}: 当前没有三网家宽探针, 跳过")
            continue
        # 每地区最多 2 个, 优先不同运营商, 顺序 电信>联通>移动
        picked, seen_carrier, seen_asn = [], set(), set()
        for want in ("电信", "联通", "移动"):
            for p in here:
                if p["carrier"] == want and want not in seen_carrier and p["asn"] not in seen_asn:
                    picked.append(p); seen_carrier.add(want); seen_asn.add(p["asn"])
                    break
            if len(picked) >= 2:
                break
        for p in picked:
            locs.append({"country": "CN", "city": p["city"], "asn": p["asn"], "limit": 1})
    return locs

try:
    probes = fetch_probes()
except Exception as e:
    probes = []
    print("拉取 Globalping 探针列表失败:", e)

if os.environ.get("LIST_PROBES") == "1":
    print("\n=== 当前国内三网可用探针 ===")
    for p in sorted(probes, key=lambda x: (x["city"], x["carrier"])):
        print(f"{p['city']}:{p['asn']}  {p['carrier']}  {p['network']}")
    print("\n自定义示例: ./route-test.sh --probes Beijing:9808,Shanghai:4837,Chongqing:4134")
    raise SystemExit(0)

custom = os.environ.get("PROBES", "").strip()
if custom:
    locs = parse_custom(custom)
    print("\n=== 去程探针 (自定义) ===")
else:
    regions = [r.strip() for r in os.environ.get("REGIONS", "").split(",") if r.strip()]
    locs = select_by_regions(regions, probes)
    print(f"\n=== 去程探针 (地区: {', '.join(regions)}) ===")
for loc in locs:
    print(f"  {loc['city']} AS{loc['asn']} {carrier_of(loc['asn']) or ''}")
if not locs:
    print("没有可用探针, 去程跳过 (可用 --list-probes 看当前探针)")
    raise SystemExit(0)
if os.environ.get("DRY_RUN") == "1":
    print("\n(dry-run, 未发测量)")
    raise SystemExit(0)

def src(fam, dst):
    out = subprocess.check_output(["ip", fam, "route", "get", dst], text=True)
    return re.search(r"src (\S+)", out).group(1)

def mask(ip):
    addr = ipaddress.ip_address(ip)
    if addr.version == 4:
        return ".".join(ip.split(".")[:2]) + ".*.*"
    return ":".join(addr.exploded.split(":")[:3]) + ":****"

targets = []
for s in os.environ.get("STACKS", "4 6").split():
    manual = os.environ.get("TARGET" + s, "").strip()
    try:
        if manual:
            ip = str(ipaddress.ip_address(manual))
            if ipaddress.ip_address(ip).version != int(s):
                raise ValueError(f"--target{s} 不是 IPv{s} 地址")
        elif s == "4":
            ip = src("-4", "1.1.1.1")
        else:
            ip = src("-6", "2606:4700:4700::1111")
        if not ipaddress.ip_address(ip).is_global:
            print(f"\n=== IPv{s} 本机地址 {mask(ip)} 不是公网地址 (NAT?), 去程跳过; "
                  f"有公网 IP 可用 --target{s} 指定 ===")
            continue
        targets.append((f"IPv{s}", ip, mask(ip)))
    except Exception as e:
        print(f"\n=== IPv{s} 本机地址获取失败, 跳过: {e} ===")

for name, target, masked in targets:
    print(f"\n=== 去程 {name} Globalping 探针 -> 本机 {masked} ===")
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

if [ "$DO_RETURN" = 1 ] && [ "$LIST_PROBES" = 0 ] && [ "$DRY_RUN" = 0 ]; then
echo
echo "=== 回程 本机 -> 三网锚点 (城市: $RETURN_CITIES) ==="
for city in $(echo "$RETURN_CITIES" | tr ',' ' '); do
  case "$city" in
    pek|北京) city=pek; cityname=北京 ;;
    sha|上海) city=sha; cityname=上海 ;;
    can|广州) city=can; cityname=广州 ;;
    *) echo "未知回程城市: $city (可选 pek/sha/can), 跳过"; continue ;;
  esac
  for spec in "4 电信 4134" "4 联通 4837" "4 移动 9808" \
              "6 电信 4134" "6 联通 4837" "6 移动 9808"; do
    set -- $spec
    case " $STACKS " in *" $1 "*) ;; *) continue ;; esac
    host="ipv$1.$city-$3.endpoint.nxtrace.org"
    echo
    echo "--- IPv$1 $cityname$2 $host ---"
    if command -v ping >/dev/null 2>&1; then
      ping -$1 -c 10 -W 2 "$host" || true
    else
      echo "没有 ping, 跳过 ping"
    fi
    if command -v mtr >/dev/null 2>&1; then
      mtr -$1 -r -c 10 "$host" || true
    elif command -v traceroute >/dev/null 2>&1; then
      traceroute -$1 -w 2 -q 2 -m 30 "$host" || true
    else
      echo "没有 mtr/traceroute, 跳过逐跳 (不自动安装)"
    fi
  done
done
fi

echo
echo "=== 完成 ==="
echo "判读提醒: 去程 traceroute 总延迟是往返值, 不是单程;"
echo "锚点 ping 100% 丢包多为 ICMP 过滤, 看 mtr 末可见跳; ICMP 丢包不等于 TCP 丢包。"
