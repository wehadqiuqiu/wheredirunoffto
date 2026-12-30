#!/bin/sh
# 双栈三网去回程测试
# 去程: Globalping 国内探针 对本机 IPv4 / IPv6 做 traceroute
#       终端运行时弹城市选项 (可多选, 默认广州), 非终端默认 5 地区
#       自动从当前在线探针里挑三网家宽探针, 缺网从其他城市补齐并备注
# 回程: 本机 ping + mtr/traceroute 到三网锚点 (NextTrace 维护, 默认广州, 可选北京/上海)
# 默认只读测试: 不安装软件, 不改配置/防火墙/sysctl/qdisc, 不重启服务 (--bootstrap 显式开启才装依赖)
# 输出中本机 IP 已打码; 注意去程需要把本机完整 IP 发给 Globalping API
#
# 用法:
#   ./route-test.sh                    # 默认自动: 双栈机器测双栈, 单栈机器只测有的那栈
#   ./route-test.sh --stack dual       # 强制双栈 (缺哪栈就报错跳过哪栈)
#   ./route-test.sh --stack 6          # 只测 IPv6 (同 --ipv6-only)
#   ./route-test.sh --stack 4          # 只测 IPv4 (同 --ipv4-only)
#   ./route-test.sh --go-only          # 只测去程
#   ./route-test.sh --return-only      # 只测回程
#   ./route-test.sh --city 广州,桂林   # 选城市 (可多选, 也可 --city ac; 终端运行时会弹选项)
#   ./route-test.sh --regions 北京,上海,成都
#                                      # 自定义地区 (中英文都行, 逗号分隔)
#   ./route-test.sh --probes Beijing:9808,Shanghai:4837,Chongqing:4134
#                                      # 自定义探针 (城市:ASN, 逗号分隔, 优先级最高)
#   ./route-test.sh --return-cities pek,sha,can
#                                      # 回程锚点城市: pek北京 sha上海 can广州 (默认 can)
#   ./route-test.sh --return-all       # 回程三城全测 (北京+上海+广州, 同 --return-cities pek,sha,can)
#   ./route-test.sh --target4 203.0.113.10 --target6 2001:db8::1
#                                      # NAT/多IP 时手动指定去程目标 (默认自动取本机公网IP)
#                                      # NAT 鸡填商家给的公网入口 IP, --tcp-port 填映射后的外部端口
#   ./route-test.sh --nat4             # 强制按 NAT 处理 IPv4 去程 (本机地址看着像公网但端口是共享时)
#   ./route-test.sh --nat6             # 同上, IPv6; --nat 两栈都强制
#   ./route-test.sh --html             # 额外生成图形化线路图 wheredirunoffto-日期时间.html
#   ./route-test.sh --html=图.html     # 指定图形化线路图文件名
#   ./route-test.sh --no-trace        # 跑完删除 wheredirunoffto-日期时间.txt/线路图/JSON, 机器上不留文件 (网络记录删不掉, 见 README)
#   ./route-test.sh --share            # 线路图上传 temp.sh 生成链接 (手机点开看, 约3天过期; 默认不上传)
#   ./route-test.sh --json=result.json # 额外保存结构化结果 JSON
#   ./route-test.sh --tcp-port 8443    # 去程 TCP 延迟测的端口 (默认 443, 0 或 --no-tcp 关闭)
#   ./route-test.sh --quick            # 快速模式: 只测 TCP 延迟 + 回程 ping, 不做逐跳
#   ./route-test.sh --compare old.json # 与上次 --json 结果对比 (如中午 vs 晚高峰)
#   ./route-test.sh --source4 203.0.113.10 --source6 2001:db8::1
#                                      # 回程绑定源地址 (双网卡/多IP 时测节点实际出口)
#   ./route-test.sh --no-asn           # 不查跳点 ASN (默认批量查 ip-api 标骨干网名)
#   ./route-test.sh --list-probes      # 列出当前国内三网可用探针
#   ./route-test.sh --dry-run          # 只打印将选用的探针, 不发测量
#   ./route-test.sh --version          # 打印版本
#   ./route-test.sh --doctor           # 只做环境体检 (依赖/权限/出站/NAT 形态), 不发测量
#   ./route-test.sh --bootstrap        # 缺核心依赖时先用 apk/apt 装 (显式开启才装, 默认不装)
# 环境变量: ROUTE_TEST_REGIONS / ROUTE_TEST_PROBES / ROUTE_TEST_RETURN_CITIES (参数优先)
# 保存结果: ./route-test.sh | tee wheredirunoffto-日期时间.txt
set -u
export PYTHONUTF8=1
VERSION="0.24.5"

STACK_MODE="auto"
STACKS="4 6"
DO_GO=1
DO_RETURN=1
REGIONS="${ROUTE_TEST_REGIONS:-Beijing,Shanghai,Guangzhou,Wuhan,Chongqing}"
CITY="${ROUTE_TEST_CITY:-}"
PROBES="${ROUTE_TEST_PROBES:-}"
RETURN_CITIES="${ROUTE_TEST_RETURN_CITIES:-can}"
TARGET4=""
TARGET6=""
LIST_PROBES=0
DRY_RUN=0
RUN_TS=$(date +%Y%m%d-%H%M%S)
HTML_FILE=""
SHARE=0
NO_TRACE=0
JSON_FILE=""
TCP_PORT=443
LOOKUP_ASN=1
SOURCE4=""
SOURCE6=""
QUICK=0
COMPARE_FILE=""
NAT4=0
NAT6=0
DOCTOR=0
BOOTSTRAP=0
EXPLICIT_SEL=0
DATA_DIR="$(mktemp -d)" || { echo "mktemp 失败, 无法创建临时目录" >&2; exit 1; }
[ -n "$DATA_DIR" ] && [ -d "$DATA_DIR" ] || { echo "临时目录不可用" >&2; exit 1; }
mask_stream() {
  sed -E 's/^HOST: [^ ]+/HOST: (本机)/; s/\bip-[0-9]+-[0-9]+-[0-9]+-[0-9]+/ip-*.*.*.*/g; s/\b10\.[0-9]+\.[0-9]+\.[0-9]+/10.*.*.*/g; s/\b192\.168\.[0-9]+\.[0-9]+/192.168.*.*/g; s/\b172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+/172.*.*.*/g; s/\b100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+/100.*.*.*/g; s/\b169\.254\.[0-9]+\.[0-9]+/169.254.*.*/g; s/\b(f[cd][0-9a-fA-F]{2}|fe[89ab][0-9a-fA-F]):[0-9a-fA-F:]+/\1:****/g'
}
mask_first_hops() {
  # 回程前 3 跳靠近本机: 终端输出打码 (存档文件保留原值供判定)
  awk '/^[ ]*[123][.| ]/ { gsub(/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/, "*.*.*.*"); gsub(/[0-9a-fA-F]*:[0-9a-fA-F]*:[0-9a-fA-F:]*/, "****") } { print }'
}
cleanup() {
  if [ "$NO_TRACE" = "1" ]; then
    rm -f ${HTML_FILE:+"$HTML_FILE"} ${JSON_FILE:+"$JSON_FILE"}
    # 只删本次运行新产生的 wheredirunoffto-*.txt (tee 写的), 不动已有的任何文件
    for f in wheredirunoffto-*.txt; do
      [ -e "$f" ] || continue
      [ "$f" -nt "$DATA_DIR/marker" ] && rm -f "$f"
    done
  fi
  rm -rf "$DATA_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
while [ $# -gt 0 ]; do
  case "$1" in
    --ipv4-only) STACK_MODE="4" ;;
    --ipv6-only) STACK_MODE="6" ;;
    --stack) shift; [ $# -gt 0 ] || { echo "--stack 缺值 (auto/dual/4/6)" >&2; exit 1; }; STACK_MODE="$1" ;;
    --stack=*) STACK_MODE="${1#--stack=}" ;;
    --go-only) DO_RETURN=0 ;;
    --return-only) DO_GO=0 ;;
    --city) shift; [ $# -gt 0 ] || { echo "--city 缺值 (如 广州 或 ac 多选)" >&2; exit 1; }; CITY="$1" ;;
    --city=*) CITY="${1#--city=}" ;;
    --regions) shift; [ $# -gt 0 ] || { echo "--regions 缺值" >&2; exit 1; }; REGIONS="$1"; EXPLICIT_SEL=1 ;;
    --regions=*) REGIONS="${1#--regions=}"; EXPLICIT_SEL=1 ;;
    --probes) shift; [ $# -gt 0 ] || { echo "--probes 缺值" >&2; exit 1; }; PROBES="$1"; EXPLICIT_SEL=1 ;;
    --probes=*) PROBES="${1#--probes=}"; EXPLICIT_SEL=1 ;;
    --return-cities) shift; [ $# -gt 0 ] || { echo "--return-cities 缺值" >&2; exit 1; }; RETURN_CITIES="$1"; EXPLICIT_SEL=1 ;;
    --return-cities=*) RETURN_CITIES="${1#--return-cities=}"; EXPLICIT_SEL=1 ;;
    --return-all) RETURN_CITIES="pek,sha,can"; EXPLICIT_SEL=1 ;;
    --target4) shift; [ $# -gt 0 ] || { echo "--target4 缺值" >&2; exit 1; }; TARGET4="$1" ;;
    --target4=*) TARGET4="${1#--target4=}"; [ -n "$TARGET4" ] || { echo "--target4= 不能是空的" >&2; exit 1; } ;;
    --target6) shift; [ $# -gt 0 ] || { echo "--target6 缺值" >&2; exit 1; }; TARGET6="$1" ;;
    --target6=*) TARGET6="${1#--target6=}"; [ -n "$TARGET6" ] || { echo "--target6= 不能是空的" >&2; exit 1; } ;;
    --html) HTML_FILE="wheredirunoffto-$RUN_TS.html" ;;
    --html=*) HTML_FILE="${1#--html=}"; [ -n "$HTML_FILE" ] || { echo "--html= 不能是空的" >&2; exit 1; } ;;
    --no-trace) NO_TRACE=1 ;;
    --share) SHARE=1; [ -n "$HTML_FILE" ] || HTML_FILE="wheredirunoffto-$RUN_TS.html" ;;
    --json) JSON_FILE="wheredirunoffto-$RUN_TS.json" ;;
    --json=*) JSON_FILE="${1#--json=}"; [ -n "$JSON_FILE" ] || { echo "--json= 不能是空的" >&2; exit 1; } ;;
    --tcp-port) shift; [ $# -gt 0 ] || { echo "--tcp-port 缺值" >&2; exit 1; }; TCP_PORT="$1" ;;
    --tcp-port=*) TCP_PORT="${1#--tcp-port=}" ;;
    --no-tcp) TCP_PORT=0 ;;
    --no-asn) LOOKUP_ASN=0 ;;
    --source4) shift; [ $# -gt 0 ] || { echo "--source4 缺值" >&2; exit 1; }; SOURCE4="$1" ;;
    --source4=*) SOURCE4="${1#--source4=}" ;;
    --source6) shift; [ $# -gt 0 ] || { echo "--source6 缺值" >&2; exit 1; }; SOURCE6="$1" ;;
    --source6=*) SOURCE6="${1#--source6=}" ;;
    --nat) NAT4=1; NAT6=1 ;;
    --nat4) NAT4=1 ;;
    --nat6) NAT6=1 ;;
    --doctor) DOCTOR=1 ;;
    --bootstrap) BOOTSTRAP=1 ;;
    --quick) QUICK=1 ;;
    --compare) shift; [ $# -gt 0 ] || { echo "--compare 缺值" >&2; exit 1; }; COMPARE_FILE="$1" ;;
    --compare=*) COMPARE_FILE="${1#--compare=}" ;;
    --list-probes) LIST_PROBES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      if [ -f "$0" ]; then
        awk '/^set -u/{exit} /^#[^!]/{sub(/^# ?/,""); print}' "$0"
      else
        echo "route-test $VERSION (管道运行, 完整用法见 https://github.com/wehadqiuqiu/wheredirunoffto )"
        echo "常用: --doctor 体检 / --bootstrap 装依赖 / --quick 快速 / --html 线路图 / --json 结果 / --nat4 --target4 入口IP --tcp-port 外部端口 (NAT 鸡)"
      fi
      exit 0 ;;
    -V|--version) echo "route-test $VERSION"; exit 0 ;;
    *) echo "未知参数: $1 (用 --help 看用法)" >&2; exit 1 ;;
  esac
  shift
done
touch "$DATA_DIR/marker"

# 交互选城市 (可多选): 去程用所选城市三网探针, 回程锚点就近京/沪/穗
if [ -z "$CITY" ] && [ "$EXPLICIT_SEL" = 0 ] && [ "$LIST_PROBES" = 0 ] && [ "$DOCTOR" = 0 ] && (exec 9<>/dev/tty) 2>/dev/null; then
  echo "选择测试城市 (可多选, 如 ac = 北京+广州):" >/dev/tty
  echo "  a) 北京   b) 上海   c) 广州   d) 武汉   e) 重庆   f) 其他城市…" >/dev/tty
  printf "输入字母回车 (直接回车 = c 广州): " >/dev/tty
  read _choice </dev/tty || _choice=""
  [ -n "$_choice" ] || _choice="c"
  case "$_choice" in
    *f*)
      echo "  深圳 成都 杭州 西安 长沙 昆明 南宁 桂林 东莞 宁波" >/dev/tty
      echo "  郑州 济南 南京 天津 青岛 厦门 福州 合肥 苏州" >/dev/tty
      printf "输入城市名 (多个用空格分隔, 直接回车 = 广州): " >/dev/tty
      read _other </dev/tty || _other=""
      CITY="$(echo "$_choice" | tr -d 'f, ')"
      [ -n "$_other" ] && CITY="$CITY,$_other"
      [ -n "$CITY" ] || CITY="c"
      ;;
    *) CITY="$_choice" ;;
  esac
fi
if [ -n "$CITY" ]; then
  REGIONS=""; RETURN_CITIES=""; CITY_GROUPS=""
  _add_city() {
    case ",$REGIONS," in *",$1,"*) ;; *) REGIONS="${REGIONS:+$REGIONS,}$1" ;; esac
    case ",$RETURN_CITIES," in *",$2,"*) ;; *) RETURN_CITIES="${RETURN_CITIES:+$RETURN_CITIES,}$2" ;; esac
    case ",$CITY_GROUPS," in *",$1:$2,"*) ;; *) CITY_GROUPS="${CITY_GROUPS:+$CITY_GROUPS,}$1:$2" ;; esac
  }
  # 纯字母组合 acde 拆成单字母多选
  case "$CITY" in *[!a-e]*) ;; *) CITY="$(echo "$CITY" | sed 's/./&,/g')" ;; esac
  _oldifs=$IFS; IFS=', '
  for _c in $CITY; do
    case "$_c" in
      a|北京|Beijing|beijing) _add_city Beijing pek ;;
      b|上海|Shanghai|shanghai) _add_city Shanghai sha ;;
      c|广州|Guangzhou|guangzhou) _add_city Guangzhou can ;;
      d|武汉|Wuhan|wuhan) _add_city Wuhan can ;;
      e|重庆|Chongqing|chongqing) _add_city Chongqing can ;;
      深圳|Shenzhen|shenzhen) _add_city Shenzhen can ;;
      成都|Chengdu|chengdu) _add_city Chengdu can ;;
      杭州|Hangzhou|hangzhou) _add_city Hangzhou sha ;;
      西安|Xi\'an|xi\'an|Xian|xian) _add_city "Xi\'an" pek ;;
      长沙|Changsha|changsha) _add_city Changsha can ;;
      昆明|Kunming|kunming) _add_city Kunming can ;;
      南宁|Nanning|nanning) _add_city Nanning can ;;
      桂林|Guilin|guilin) _add_city Guilin can ;;
      东莞|Dongguan|dongguan) _add_city Dongguan can ;;
      宁波|Ningbo|ningbo) _add_city Ningbo sha ;;
      郑州|Zhengzhou|zhengzhou) _add_city Zhengzhou pek ;;
      济南|Jinan|jinan) _add_city Jinan pek ;;
      南京|Nanjing|nanjing) _add_city Nanjing sha ;;
      天津|Tianjin|tianjin) _add_city Tianjin pek ;;
      青岛|Qingdao|qingdao) _add_city Qingdao pek ;;
      厦门|Xiamen|xiamen) _add_city Xiamen sha ;;
      福州|Fuzhou|fuzhou) _add_city Fuzhou sha ;;
      合肥|Hefei|hefei) _add_city Hefei sha ;;
      苏州|Suzhou|suzhou) _add_city Suzhou sha ;;
      "") ;;
      *) echo "--city 不认识这个城市: $_c" >&2; exit 1 ;;
    esac
  done
  IFS=$_oldifs
  echo "已选城市: $REGIONS (回程锚点 $RETURN_CITIES)"
fi

[ "$DO_GO" = 0 ] && [ "$DO_RETURN" = 0 ] && { echo "--go-only 与 --return-only 不能同时用" >&2; exit 1; }

# 参数先行校验: 写错就立刻报错, 不要测半天才发现 (fail fast)
[ -n "$REGIONS" ] || { echo "--regions 不能是空的 (如 --regions 北京,上海)" >&2; exit 1; }
if [ -n "$PROBES" ]; then
  _oldifs=$IFS; IFS=,
  for _p in $PROBES; do
    case "$_p" in
      *:[0-9]*) ;;
      *) echo "--probes 格式不对: $_p (应为 城市:ASN, 如 Beijing:9808)" >&2; IFS=$_oldifs; exit 1 ;;
    esac
  done
  IFS=$_oldifs
fi
if [ -n "$COMPARE_FILE" ] && [ ! -r "$COMPARE_FILE" ]; then
  echo "--compare 文件不存在或读不了: $COMPARE_FILE" >&2; exit 1
fi
for _f in "$HTML_FILE" "$JSON_FILE"; do
  [ -n "$_f" ] || continue
  _d=$(dirname "$_f")
  [ -d "$_d" ] && [ -w "$_d" ] || { echo "输出路径写不了 (目录不存在或无权限): $_f" >&2; exit 1; }
done

if [ "$BOOTSTRAP" = 1 ] && { ! command -v python3 >/dev/null 2>&1 || ! command -v ip >/dev/null 2>&1 || ! command -v ping >/dev/null 2>&1; }; then
  echo "缺核心依赖 (python3/ip/ping), 按 --bootstrap 安装..."
  if command -v apk >/dev/null 2>&1; then
    apk add --no-cache python3 iproute2 iputils curl ca-certificates || { echo "apk 安装失败 (磁盘空间/源的问题), 看上面报错" >&2; exit 1; }
  elif command -v apt-get >/dev/null 2>&1; then
    apt-get update && apt-get install -y python3 iproute2 iputils-ping curl ca-certificates || { echo "apt 安装失败, 看上面报错" >&2; exit 1; }
  else
    echo "不认识这台的包管理器 (无 apk/apt-get), 请手动装 python3" >&2; exit 1
  fi
fi

if [ "$DOCTOR" = 1 ]; then
echo "=== route-test doctor v$VERSION ==="
if [ -r /etc/os-release ]; then sed -n 's/^PRETTY_NAME="\{0,1\}\([^"]*\)"\{0,1\}$/系统: \1/p' /etc/os-release | head -n 1; fi
if [ -r /proc/meminfo ]; then awk '/^MemAvailable:/{printf "可用内存: %d MB\n", $2/1024}' /proc/meminfo; fi
for cmd in python3 ip ping ping6 mtr traceroute curl wget; do
  if command -v "$cmd" >/dev/null 2>&1; then echo "有 $cmd"; else echo "缺 $cmd"; fi
done
if ! command -v python3 >/dev/null 2>&1; then
  echo "核心依赖 python3 缺失, 脚本跑不起来。"
  if command -v apk >/dev/null 2>&1; then echo "Alpine 安装: apk add python3 iproute2 iputils curl ca-certificates"
  elif command -v apt-get >/dev/null 2>&1; then echo "Debian/Ubuntu 安装: apt-get update && apt-get install -y python3 iproute2 iputils-ping curl ca-certificates"
  fi
  exit 1
fi
python3 - <<'PY'
import ipaddress, json, re, subprocess, sys, urllib.request
print("python", sys.version.split()[0])
for fam, dst in (("-4", "1.1.1.1"), ("-6", "2606:4700:4700::1111")):
    ip = None
    try:
        out = subprocess.check_output(["ip", fam, "route", "get", dst], text=True, stderr=subprocess.DEVNULL)
        m = re.search(r"src (\S+)", out)
        ip = m.group(1) if m else None
    except Exception:
        pass
    if not ip:
        try:
            out = subprocess.check_output(["ip", fam, "addr", "show", "scope", "global"], text=True, stderr=subprocess.DEVNULL)
            m = re.search(r"inet6? (\S+?)/", out)
            ip = m.group(1) if m else None
        except Exception:
            pass
    if ip:
        addr = ipaddress.ip_address(ip)
        kind = "公网" if addr.is_global else "私网/NAT"
        masked = ".".join(ip.split(".")[:2]) + ".*.*" if addr.version == 4 else ":".join(addr.exploded.split(":")[:3]) + ":****"
        print(f"IPv{fam[1]} 本机源地址 {masked} ({kind}, 已打码)")
    else:
        print(f"IPv{fam[1]} 取不到源地址 (无此栈或缺 ip 命令)")
try:
    r = subprocess.run(["ping", "-c", "1", "-W", "1", "127.0.0.1"], capture_output=True, text=True, timeout=5)
    tail = (r.stdout + r.stderr).strip().splitlines()
    print("ping 权限:", "可用" if r.returncode == 0 else "不可用/被限 " + (tail[-1][:80] if tail else ""))
except Exception as e:
    print("ping 权限: 测不了", e)
try:
    req = urllib.request.Request("https://api.globalping.io/v1/probes", headers={"User-Agent": "route-test-doctor"})
    with urllib.request.urlopen(req, timeout=15) as resp:
        probes = json.load(resp)
    print(f"出站 HTTPS 到 Globalping: 通 (在线探针 {len(probes)} 个)")
except Exception as e:
    print("出站 HTTPS 到 Globalping: 不通", e)
print("结论: python3 在 + 出站通 = 能跑; 缺 mtr/traceroute 只影响回程逐跳, 缺 ping 权限只影响回程 ping。")
import shutil
if not shutil.which("mtr") and not shutil.which("traceroute"):
    print("想看回程逐跳可装 mtr: Alpine `apk add mtr` / Debian `apt-get install -y mtr-tiny` (不装也能测 ping)。")
print("NAT 鸡测去程还需商家映射的 TCP 外部端口 (--target4 入口IP --tcp-port 外部端口)。")
PY
exit 0
fi

case "$TCP_PORT" in
  ''|*[!0-9]*) echo "--tcp-port 只接受 0-65535 的数字, 收到: $TCP_PORT" >&2; exit 1 ;;
esac
[ "$TCP_PORT" -le 65535 ] || { echo "--tcp-port 只接受 0-65535 的数字, 收到: $TCP_PORT" >&2; exit 1; }

case "$SOURCE4" in
  '') ;;
  *[!0-9.]*|.*|*.|*..*) echo "--source4 格式不对: $SOURCE4" >&2; exit 1 ;;
  *)
    _old_ifs=$IFS; IFS=.; set -- $SOURCE4; IFS=$_old_ifs
    [ $# -eq 4 ] || { echo "--source4 格式不对: $SOURCE4" >&2; exit 1; }
    for _oct in "$@"; do
      [ "$_oct" -le 255 ] 2>/dev/null || { echo "--source4 格式不对: $SOURCE4" >&2; exit 1; }
    done
    ;;
esac
case "$SOURCE6" in
  '') ;;
  *[!0-9a-fA-F:]*) echo "--source6 格式不对: $SOURCE6" >&2; exit 1 ;;
esac
if [ "$DO_RETURN" = 1 ]; then
  _valid_city=0
  for _c in $(echo "$RETURN_CITIES" | tr ',' ' '); do
    case "$_c" in pek|sha|can|北京|上海|广州) _valid_city=1 ;; esac
  done
  [ "$_valid_city" = 1 ] || { echo "--return-cities 没有有效城市 (可选 pek/sha/can): $RETURN_CITIES" >&2; exit 1; }
fi

case "$STACK_MODE" in
  auto)
    STACKS=""
    if command -v ip >/dev/null 2>&1; then
      if ip -4 route get 1.1.1.1 >/dev/null 2>&1 || ip -4 addr show scope global 2>/dev/null | grep -q 'inet '; then STACKS="$STACKS 4"; fi
      if ip -6 route get 2606:4700:4700::1111 >/dev/null 2>&1 && ip -6 addr show scope global 2>/dev/null | grep -E 'inet6 [23]' >/dev/null; then STACKS="$STACKS 6"; fi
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
LIST_PROBES="$LIST_PROBES" DRY_RUN="$DRY_RUN" DATA_DIR="$DATA_DIR" TCP_PORT="$TCP_PORT" QUICK="$QUICK" NAT4="$NAT4" NAT6="$NAT6" CITY_GROUPS="${CITY_GROUPS:-}" python3 - <<'PY'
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

def gp_headers(extra=None):
    h = dict(extra or {})
    tok = os.environ.get("GLOBALPING_TOKEN", "").strip()
    if tok:
        h["Authorization"] = "Bearer " + tok
    return h

def fetch_probes():
    # 探针列表约 2.4MB, urllib 大响应偶发 IncompleteRead 截断; 优先 curl/wget, 兜底重试
    import gzip, shutil
    url = "https://api.globalping.io/v1/probes"
    tok = os.environ.get("GLOBALPING_TOKEN", "").strip()
    probes = None
    for tool in ("curl", "wget"):
        if not shutil.which(tool):
            continue
        cmd = (["curl", "-fsS", "--compressed", "-m", "30"] if tool == "curl"
               else ["wget", "-qO-", "-T", "30"])
        if tok:
            cmd += (["-H", "Authorization: Bearer " + tok] if tool == "curl"
                    else ["--header=Authorization: Bearer " + tok])
        try:
            raw = subprocess.check_output(cmd + [url], stderr=subprocess.DEVNULL)
            probes = json.loads(raw)
            break
        except Exception:
            pass
    last = None
    for attempt in range(5 if probes is None else 0):
        try:
            req = urllib.request.Request(url, headers=gp_headers({"Accept-Encoding": "gzip"}))
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read()
                if r.headers.get("Content-Encoding") == "gzip":
                    raw = gzip.decompress(raw)
            probes = json.loads(raw)
            break
        except Exception as e:
            last = e
            time.sleep(2 * (attempt + 1))
    else:
        if probes is None:
            raise last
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
                    "network": loc.get("network"), "carrier": carrier,
                    "lat": loc.get("latitude"), "lon": loc.get("longitude")})
    return out

CITY_COORDS = {"Beijing": (39.9, 116.4), "Shanghai": (31.2, 121.5), "Guangzhou": (23.1, 113.3),
               "Shenzhen": (22.5, 114.1), "Wuhan": (30.6, 114.3), "Chongqing": (29.6, 106.5),
               "Chengdu": (30.7, 104.1), "Hangzhou": (30.3, 120.2), "Xi'an": (34.3, 108.9),
               "Changsha": (28.2, 112.9), "Kunming": (25.0, 102.7), "Nanning": (22.8, 108.4),
               "Guilin": (25.3, 110.3), "Dongguan": (23.0, 113.8), "Ningbo": (29.9, 121.6),
               "Zhengzhou": (34.8, 113.6), "Jinan": (36.7, 117.0), "Nanjing": (32.1, 118.8),
               "Tianjin": (39.1, 117.2), "Qingdao": (36.1, 120.4), "Xiamen": (24.5, 118.1),
               "Fuzhou": (26.1, 119.3), "Hefei": (31.9, 117.3), "Suzhou": (31.3, 120.6)}

def nearest_probe(probes, city, carrier, exclude=None):
    """缺网补齐: 全国同运营商探针里离该城最近的 (不同城市没关系, 备注来源)"""
    excl = exclude if isinstance(exclude, set) else ({exclude} if exclude else set())
    cand = [p for p in probes if p["carrier"] == carrier and p.get("lat") is not None
            and (p["city"], p["asn"]) not in excl]
    if not cand:
        cand = [p for p in probes if p["carrier"] == carrier
                and (p["city"], p["asn"]) not in excl]
        return cand[0] if cand else None
    base = CITY_COORDS.get(city)
    if not base:
        same = [p for p in cand if p["city"] and p["city"].lower() == city.lower()]
        base = (same[0]["lat"], same[0]["lon"]) if same else None
    if not base:
        return cand[0]
    return min(cand, key=lambda p: (p["lat"] - base[0]) ** 2 + (p["lon"] - base[1]) ** 2)

def parse_custom(spec):
    locs = []
    for part in spec.split(","):
        part = part.strip()
        if not part:
            continue
        city, _, asn = part.partition(":")
        city = ALIASES.get(city.strip(), city.strip())
        if city.isascii():
            city = city.title().replace("'A", "'a")  # Xi'an 不要变 Xi'An
        if not city or not asn.strip().isdigit():
            print(f"探针格式不对: {part} (应为 城市:ASN, 如 Beijing:9808)")
            continue
        loc = {"country": "CN", "city": city, "asn": int(asn), "limit": 1, "group": city}
        if loc not in locs:
            locs.append(loc)
    return locs

def select_by_regions(regions, probes):
    locs, seen_city = [], set()
    for idx, region in enumerate(regions):
        city = ALIASES.get(region, region)
        if city.lower() in seen_city:
            continue
        seen_city.add(city.lower())
        pref = [4134, 4837, 9808, 9929, 4809, 4808, 17621]
        here = sorted((p for p in probes if p["city"] and p["city"].lower() == city.lower()),
                      key=lambda p: pref.index(p["asn"]) if p["asn"] in pref else 99)
        # 该城无探针也走补齐, 保证每座选中的城市都有一页
        # 每地区最多 3 个, 优先不同运营商; 优先顺序按地区轮换, 五地区 collectively 覆盖三网
        carriers = ("电信", "联通", "移动")
        order = carriers[idx % 3:] + carriers[:idx % 3]
        picked, seen_carrier, seen_asn = [], set(), set()
        for want in order:
            for p in here:
                if p["carrier"] == want and want not in seen_carrier and p["asn"] not in seen_asn:
                    picked.append(p); seen_carrier.add(want); seen_asn.add(p["asn"])
                    break
            if len(picked) >= 3:
                break
        for p in picked:
            locs.append({"country": "CN", "city": p["city"], "asn": p["asn"], "limit": 1, "group": city})
        # 每城三网不全时自动从其他城市补齐缺的运营商, 小字备注来源
        for want in carriers:
            if want in seen_carrier:
                continue
            p = nearest_probe(probes, city, want)
            if p:
                locs.append({"country": "CN", "city": p["city"], "asn": p["asn"], "limit": 1, "group": city})
                print(f"  (注: {region}无{want}探针, 以最近的 {p['city']} {want} 补齐)")
                seen_carrier.add(want)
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
if locs:
    covered = {carrier_of(l["asn"]) for l in locs} - {None}
    cities = {l["city"] for l in locs}
    print(f"覆盖: {len(cities)} 个地区 / {'、'.join(sorted(covered))} 共 {len(locs)} 个探针"
          + ("" if len(covered) >= 3 else " (三网未集齐, 结果只代表测到的运营商)"))
if not locs:
    print("没有可用探针, 去程跳过 (可用 --list-probes 看当前探针)")
    raise SystemExit(0)
if os.environ.get("DRY_RUN") == "1":
    print("\n(dry-run, 未发测量)")
    raise SystemExit(0)

def src(fam, dst):
    try:
        out = subprocess.check_output(["ip", fam, "route", "get", dst], text=True,
                                      stderr=subprocess.DEVNULL)
        m = re.search(r"src (\S+)", out)
        if m:
            return m.group(1)
    except Exception:
        pass
    out = subprocess.check_output(["ip", fam, "addr", "show", "scope", "global"],
                                  text=True, stderr=subprocess.DEVNULL)
    cands = re.findall(r"inet6? (\S+?)/", out)
    for c in cands:  # 优先公网 (ULA/私网排后面, NAT 场景仍能取到)
        try:
            if ipaddress.ip_address(c).is_global:
                return c
        except Exception:
            pass
    if not cands:
        raise ValueError("ip addr 里没有 global 地址")
    return cands[0]

def mask(ip):
    addr = ipaddress.ip_address(ip)
    if addr.version == 4:
        return ".".join(ip.split(".")[:2]) + ".*.*"
    return ":".join(addr.exploded.split(":")[:3]) + ":****"

targets = []
notes = []
for s in os.environ.get("STACKS", "4 6").split():
    imds_hint = ""
    manual = os.environ.get("TARGET" + s, "").strip()
    force_nat = os.environ.get("NAT" + s) == "1"
    try:
        try:
            local_ip = src("-" + s, "1.1.1.1" if s == "4" else "2606:4700:4700::1111")
        except Exception:
            local_ip = None
        if manual:
            ip = str(ipaddress.ip_address(manual))
            if ipaddress.ip_address(ip).version != int(s):
                raise ValueError(f"--target{s} 不是 IPv{s} 地址")
        elif local_ip and not ipaddress.ip_address(local_ip).is_global and s == "4":
            # AWS 等云机网卡是私网 IP、公网 IP 在云元数据里 (1:1 NAT, 全端口转发)
            # 只信元数据服务, 不用外部查 IP 服务 (nat 小鸡查到的是共享入口, 会测错)
            ip = local_ip
            try:
                headers = {"User-Agent": "route-test"}
                try:  # IMDSv2: 先 PUT 拿 token (HttpTokens=required 的 EC2 必须)
                    treq = urllib.request.Request(
                        "http://169.254.169.254/latest/api/token", method="PUT",
                        headers={**headers, "X-aws-ec2-metadata-token-ttl-seconds": "60"})
                    with urllib.request.urlopen(treq, timeout=2) as r:
                        token = r.read().decode().strip()
                    if token:
                        headers["X-aws-ec2-metadata-token"] = token
                except Exception:
                    pass  # 拿不到 token 就按 IMDSv1 裸请求兼容
                req = urllib.request.Request("http://169.254.169.254/latest/meta-data/public-ipv4",
                                             headers=headers)
                with urllib.request.urlopen(req, timeout=2) as r:
                    cand = r.read().decode().strip()
                if ipaddress.ip_address(cand).is_global:
                    ip = cand
                    print(f"\n=== IPv4 网卡私网, 从云元数据取到公网 IP {mask(ip)}, 按公网机测去程 ===")
            except Exception:
                imds_hint = " (云元数据 IMDS 不可用或无公网 IP, 若是 EC2 请确认 IMDS 已启用)"
        elif local_ip:
            ip = local_ip
        else:
            raise ValueError("取不到本机地址 (缺 ip 命令或无默认路由)")
        if not ipaddress.ip_address(ip).is_global:
            msg = (f"IPv{s} 本机地址 {mask(ip)} 不是公网地址 (NAT 鸡常见){imds_hint}, 去程跳过; "
                   f"想测去程用 --target{s} 填商家给的公网入口 IP, "
                   f"--tcp-port 填映射后的外部端口; 回程不受影响")
            print("\n=== " + msg + " ===")
            notes.append(msg)
            continue
        nat = force_nat or bool(manual and local_ip
                                and not ipaddress.ip_address(local_ip).is_global)
        if nat:
            print(f"\n=== IPv{s} 按 NAT 处理: 去程目标是商家公网入口 {mask(ip)}, "
                  f"TCP 端口须为映射后的外部端口 ===")
            notes.append(f"IPv{s} 为 NAT 入口测量, 目标是商家公网入口而非机器本身")
        targets.append((f"IPv{s}", ip, mask(ip), nat))
    except Exception as e:
        print(f"\n=== IPv{s} 本机地址获取失败, 跳过: {e} ===")
        notes.append(f"IPv{s} 去程跳过: {e}")

class GPError(Exception):
    def __init__(self, code, msg=""):
        super().__init__(f"HTTP {code} {msg}".strip()); self.code = code

def gp_json(url, body=None):
    # urllib 调 Globalping 偶发 Remote closed / IncompleteRead; 优先 curl
    import shutil
    tok = os.environ.get("GLOBALPING_TOKEN", "").strip()
    if shutil.which("curl"):
        cmd = ["curl", "-sS", "--compressed", "-m", "30", "-w", "\n%{http_code}"]
        if tok:
            cmd += ["-H", "Authorization: Bearer " + tok]
        if body is not None:
            cmd += ["-H", "Content-Type: application/json", "--data-binary", "@-"]
        p = subprocess.run(cmd + [url], input=json.dumps(body).encode() if body is not None else None,
                           capture_output=True)
        out = p.stdout.decode("utf-8", "replace")
        text, _, code = out.rpartition("\n")
        if p.returncode != 0 or not code.strip().isdigit():
            raise GPError(0, p.stderr.decode("utf-8", "replace").strip()[:120])
        if int(code) >= 400:
            raise GPError(int(code), text[:200])
        return json.loads(text)
    req = urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None,
                                 headers=gp_headers({"Content-Type": "application/json"} if body is not None else None))
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        raise GPError(e.code)

def measure_one(name, target, masked, loc, nat=False):
    api_loc = {k: loc[k] for k in ("country", "city", "asn", "limit") if k in loc}
    tcp_port = int(os.environ.get("TCP_PORT", "443") or 0)
    dest = f"NAT入口 {masked}" if nat else f"本机 {masked}"
    out = [f"\n=== 去程 {name} {loc['city']} AS{loc['asn']} -> {dest} ==="]
    if nat and tcp_port == 0:
        out.append("(NAT 且未给映射端口: ICMP traceroute 只能测到商家网关, 不是机器本身)")
    def create(body):
        last = None
        for attempt in range(4):
            try:
                return gp_json("https://api.globalping.io/v1/measurements", body)["id"]
            except GPError as e:
                last = e
                if e.code != 0 and e.code != 429 and e.code < 500:
                    raise
                time.sleep(3 * (attempt + 1))
            except Exception as e:
                last = e
                time.sleep(3 * (attempt + 1))
        raise last
    def poll(mid, tries=60):
        data = {"status": "unknown", "results": []}
        for _ in range(tries):
            time.sleep(3)
            try:
                data = gp_json(f"https://api.globalping.io/v1/measurements/{mid}")
            except GPError as e:
                if e.code == 0 or e.code == 429 or e.code >= 500:
                    time.sleep(5)
                    continue
                raise
            except Exception:
                time.sleep(5)
                continue
            if data.get("status") != "in-progress":
                break
        return data
    if os.environ.get("QUICK") == "1":
        data = {"status": "quick", "results": [{"probe": {"city": loc["city"],
                "asn": loc["asn"], "network": ""},
                "result": {"status": "quick", "rawOutput": "(quick 模式跳过逐跳)", "hops": []}}]}
        mid = None
    else:
        try:
            body = {"type": "traceroute", "target": target, "locations": [api_loc]}
            if nat and tcp_port > 0:
                body["measurementOptions"] = {"protocol": "TCP", "port": tcp_port}
            mid = create(body)
        except GPError as e:
            out.append(f"Globalping 创建失败 (探针可能已下线或不支持该协议栈) {e.code}")
            return None, "\n".join(out)
        except Exception as e:
            out.append(f"Globalping 请求失败: {e}")
            return None, "\n".join(out)
        out.append(f"measurement {mid}")
        try:
            data = poll(mid)
        except Exception as e:
            out.append(f"Globalping 查询失败: {e}")
            return None, "\n".join(out)
    out.append(f"status {data.get('status', 'unknown')}")
    row = None
    for item in data.get("results", []):
        probe, res = item.get("probe", {}), item.get("result", {})
        out.append(f"\n--- {name} {probe.get('city', loc['city'])} AS{probe.get('asn', loc['asn'])} {probe.get('network', '')} {res.get('status', 'unknown')} ---")
        hops = []
        for h in res.get("hops", []):
            rtts = [t["rtt"] for t in h.get("timings", []) if "rtt" in t]
            hip = h.get("resolvedAddress")
            try:
                _global = ipaddress.ip_address(hip).is_global
            except Exception:
                _global = False
            hops.append({"ip": masked if hip == target or not _global else hip,
                         "rtt": round(sum(rtts) / len(rtts), 1) if rtts else None})
        raw = res.get("rawOutput") or str(res)
        def variants(ip):
            vs = {ip, ip.replace(".", "-"), ip.replace(".", "_"), ip.replace(":", "-")}
            parts = ip.split(".")
            if len(parts) == 4:  # 倒序反向域名写法
                rev = ".".join(reversed(parts))
                vs |= {rev, rev.replace(".", "-"), rev.replace(".", "_")}
            return vs
        for variant in variants(target):
            raw = raw.replace(variant, masked)
        for h in res.get("hops", [])[-3:]:  # 本机附近末几跳打码 (含域名变体)
            hip = h.get("resolvedAddress")
            if hip and hip != target:
                try:
                    if ipaddress.ip_address(hip).is_global:
                        for variant in variants(hip):
                            raw = raw.replace(variant, "*.*.*.*")
                except Exception:
                    pass
        out.append(raw)
        tcp_avg = tcp_loss = None
        if tcp_port > 0:
            try:
                tmid = create({"type": "ping", "target": target, "locations": [api_loc],
                               "measurementOptions": {"protocol": "TCP",
                                                      "port": tcp_port, "packets": 5}})
                tdata = poll(tmid, tries=30)
                tres = tdata["results"][0]["result"]
                stats = tres.get("stats", {})
                tcp_avg, tcp_loss = stats.get("avg"), stats.get("loss")
                rtts = sorted(t["rtt"] for t in tres.get("timings", []) if "rtt" in t)
                if rtts:
                    tcp_avg = rtts[len(rtts) // 2]
                if tcp_avg is not None:
                    jitter = (max(rtts) - min(rtts)) if len(rtts) > 1 else 0
                    out.append(f"TCP {tcp_port} 延迟中位数: {tcp_avg:.0f}ms "
                               f"(抖动 {jitter:.0f}ms, 丢包 {(tcp_loss or 0):.0f}%)")
                else:
                    out.append(f"TCP {tcp_port} 无回复 (端口未开/被过滤/NAT 未映射, --tcp-port 填映射后的外部端口)")
            except Exception as e:
                out.append(f"TCP 延迟测量失败: {e}")
        row = {"stack": name, "city": probe.get("city", loc["city"]),
               "asn": probe.get("asn", loc["asn"]),
               "network": probe.get("network", ""),
               "carrier": carrier_of(probe.get("asn", loc["asn"])) or "", "group": loc.get("group", loc["city"]),
               "target": masked, "nat": nat, "status": res.get("status", "unknown"), "hops": hops,
               "tcp_avg": tcp_avg, "tcp_loss": tcp_loss}
    return row, "\n".join(out)

from concurrent.futures import ThreadPoolExecutor
jobs = [(name, target, masked, loc, nat) for name, target, masked, nat in targets for loc in locs]
rows = []
if jobs:
    print(f"\n去程共 {len(jobs)} 条, 并行测量中 (探针多时约 1-2 分钟)...")
    workers = 8
    try:
        mem_kb = int(re.search(r"MemAvailable:\s+(\d+)", open("/proc/meminfo").read()).group(1))
        if mem_kb < 262144:
            workers = 4
    except Exception:
        pass
    def safe_measure(j):
        try:
            return measure_one(*j)
        except Exception as e:
            return None, f"\n=== 去程 {j[0]} {j[3]['city']} AS{j[3]['asn']} 测量异常, 跳过: {e} ==="
    with ThreadPoolExecutor(max_workers=min(workers, len(jobs))) as ex:
        results = list(ex.map(safe_measure, jobs))
    for (name, target, masked, loc, nat), (row, text) in zip(jobs, results):
        print(text)
        _tried = {(loc["city"], loc["asn"])}
        for _attempt in range(3):
            if not (row is None or (os.environ.get("QUICK") != "1"
                                    and not row.get("hops") and row.get("tcp_avg") is None)):
                break
            alt = nearest_probe(probes, loc.get("group", loc["city"]),
                                carrier_of(loc["asn"]), exclude=_tried)
            if not alt:
                break
            print(f"\n探针 {loc['city']} AS{loc['asn']} {name} 无结果, 换最近的 "
                  f"{alt['city']} AS{alt['asn']} 同运营商重试...")
            _tried.add((alt["city"], alt["asn"]))
            row, text = measure_one(name, target, masked,
                                    {"country": "CN", "city": alt["city"],
                                     "asn": alt["asn"], "limit": 1,
                                     "group": loc.get("group", loc["city"])}, nat)
            print(text)
        if row:
            rows.append(row)
_groups = []
for _l in locs:
    if _l.get("group", _l["city"]) not in _groups:
        _groups.append(_l.get("group", _l["city"]))
for name, target, masked, nat in targets:
    for _g in _groups:
        got = {r.get("carrier") for r in rows if r.get("stack") == name and r.get("group") == _g}
        _miss = [w for w in ("电信", "联通", "移动") if w not in got]
        if _miss:
            notes.append(f"{_g} {name} 去程缺{'/'.join(_miss)}: 探针无结果且补齐重试仍失败")
with open(os.path.join(os.environ["DATA_DIR"], "go.json"), "w", encoding="utf-8") as f:
    json.dump(rows, f, ensure_ascii=False)
with open(os.path.join(os.environ["DATA_DIR"], "go-notes.json"), "w", encoding="utf-8") as f:
    json.dump(notes, f, ensure_ascii=False)
PY
fi

if [ "$DO_RETURN" = 1 ] && [ "$LIST_PROBES" = 0 ] && [ "$DRY_RUN" = 0 ]; then
echo
echo "=== 回程 本机 -> 三网锚点 (城市: $RETURN_CITIES) ==="
_seen_cities=" "
for city in $(echo "$RETURN_CITIES" | tr ',' ' '); do
  case "$city" in
    pek|北京) city=pek; cityname=北京 ;;
    sha|上海) city=sha; cityname=上海 ;;
    can|广州) city=can; cityname=广州 ;;
    *) echo "未知回程城市: $city (可选 pek/sha/can), 跳过"; continue ;;
  esac
  case "$_seen_cities" in *" $city "*) continue ;; esac
  _seen_cities="$_seen_cities$city "
  for spec in "4 电信 4134" "4 联通 4837" "4 移动 9808" \
              "6 电信 4134" "6 联通 4837" "6 移动 9808"; do
    set -- $spec
    case " $STACKS " in *" $1 "*) ;; *) continue ;; esac
    host="ipv$1.$city-$3.endpoint.nxtrace.org"
    echo
    echo "--- IPv$1 $cityname$2 $host ---"
    rfile="$DATA_DIR/return-$1-$city-$3.txt"
    : > "$rfile"
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$cityname" "$2" "$3" "$rfile" >> "$DATA_DIR/return-index.tsv"
    srcaddr=""; [ "$1" = 4 ] && srcaddr="$SOURCE4"; [ "$1" = 6 ] && srcaddr="$SOURCE6"
    pingopt=""; [ -n "$srcaddr" ] && pingopt="-I $srcaddr"
    pingfam=""; [ "$1" = 6 ] && pingfam="-6"
    if [ "$1" = 6 ] && command -v ping6 >/dev/null 2>&1; then
      ping6 $pingopt -c 10 -W 2 "$host" 2>&1 | tee -a "$rfile" | mask_stream || true
      [ "$QUICK" = 1 ] || { echo "--- 大包 ping (1452B) ---" | tee -a "$rfile"; ping6 $pingopt -c 5 -W 2 -s 1452 "$host" 2>&1 | tee -a "$rfile" | mask_stream || true; }
    elif command -v ping >/dev/null 2>&1; then
      ping $pingfam $pingopt -c 10 -W 2 "$host" 2>&1 | tee -a "$rfile" | mask_stream || true
      pktsz=1472; [ "$1" = 6 ] && pktsz=1452
      [ "$QUICK" = 1 ] || { echo "--- 大包 ping (${pktsz}B) ---" | tee -a "$rfile"; ping $pingfam $pingopt -c 5 -W 2 -s $pktsz "$host" 2>&1 | tee -a "$rfile" | mask_stream || true; }
    else
      echo "没有 ping, 跳过 ping"
    fi
    if grep -qi 'operation not permitted\|permission denied' "$rfile" 2>/dev/null && [ "${PING_PERM_HINTED:-0}" = 0 ]; then
      PING_PERM_HINTED=1
      echo "(容器/系统没给 ping 权限: 回程 ping 测不了, 这是机器权限问题不是线路问题; 后面不再重复)" | tee -a "$rfile"
    fi
    tmo=""; command -v timeout >/dev/null 2>&1 && tmo="timeout 90"
    if [ "$QUICK" = 1 ]; then
      echo "(quick 模式跳过逐跳)"
    elif command -v mtr >/dev/null 2>&1; then
      $tmo mtr -$1 -n -r -c 10 ${srcaddr:+--address "$srcaddr"} "$host" 2>&1 | tee -a "$rfile" | mask_stream | mask_first_hops || true
    elif command -v traceroute >/dev/null 2>&1; then
      $tmo traceroute $pingfam -n -w 2 -q 2 -m 30 ${srcaddr:+-s "$srcaddr"} "$host" 2>&1 | tee -a "$rfile" | mask_stream | mask_first_hops || true
    else
      echo "没有 mtr/traceroute, 跳过逐跳 (不自动安装)"
    fi
  done
done
fi

if [ "$LIST_PROBES" = 0 ] && [ "$DRY_RUN" = 0 ]; then
DATA_DIR="$DATA_DIR" SHARE="$SHARE" HTML_FILE="$HTML_FILE" JSON_FILE="$JSON_FILE" LOOKUP_ASN="$LOOKUP_ASN" COMPARE_FILE="$COMPARE_FILE" VERSION="$VERSION" CITY_GROUPS="${CITY_GROUPS:-}" python3 - <<'PYEOF'
import html, ipaddress, json, os, re, time, urllib.request, urllib.error

DATA = os.environ["DATA_DIR"]
go_rows = []
try:
    go_rows = json.load(open(os.path.join(DATA, "go.json"), encoding="utf-8"))
except Exception:
    pass

# 常见骨干/运营商网段 -> 段名 (只用于图形归类, 原始逐跳在文本输出里)
PREFIXES = [
    ("202.97.", "CT-163"), ("59.43.", "CN2"), ("240e:", "电信"),
    ("219.158.", "CU-4837"), ("2408:", "联通"), ("123.125.", "联通"),
    ("125.33.", "联通"), ("221.183.", "CMNET"), ("211.136.", "CMNET"),
    ("2409:", "CMNET"), ("223.120.", "CMI"), ("223.118.", "CMI"),
    ("2402:4f00", "CMI"), ("184.105.", "HE"), ("2001:470:", "HE"),
    ("129.250.", "NTT"), ("2001:218:", "NTT"), ("58.138.", "IIJ"),
    ("2001:240:", "IIJ"), ("221.111.", "SoftBank"), ("2001:1900:", "Lumen"),
    ("154.54.", "Cogent"), ("2001:550:", "Cogent"), ("62.115.", "Arelion"),
    ("2001:2000:", "Arelion"), ("63.218.", "GTT"), ("2001:ce8:", "GTT"),
    ("203.118.", "PCCW"), ("103.27.", "PCCW"), ("45.64.", "IX"),
]

ASN_NAMES = {4134: "CT-163", 4809: "CN2", 4837: "CU-4837", 9929: "CU-9929",
             9808: "CMNET", 58453: "CMI", 58807: "CMIN2", 10099: "CU-10099", 6939: "HE", 2914: "NTT", 2497: "IIJ",
             17676: "SoftBank", 3356: "Lumen", 174: "Cogent", 1299: "Arelion",
             3257: "GTT", 3491: "PCCW", 6453: "Tata", 9002: "RETN",
             4651: "PCCW", 4637: "Telstra", 7473: "Singtel", 4775: "Globe",
             9299: "PLDT", 2516: "KDDI", 4713: "OCN", 4694: "IDC Frontier",
             2518: "BIGLOBE", 10026: "Pacnet", 7474: "Optus", 1221: "Telstra",
             38008: "BBIX", 38895: "JPIX"}

def lookup_asns(go_list, ret_list):
    ips = []
    tagged = [(r, -3) for r in go_list] + [(r, 3) for r in ret_list]
    for r, _skip in tagged:
        _hops = r.get("hops", [])
        _hops = _hops[:-3] if _skip == -3 else _hops[3:]  # 靠近本机的跳点不发给 ip-api
        for h in _hops:
            ip = h.get("ip")
            if not ip:
                continue
            try:
                addr = ipaddress.ip_address(ip)
            except Exception:
                continue
            if addr.is_global and ip not in ips:
                ips.append(ip)
    out = {}
    if not ips or os.environ.get("LOOKUP_ASN") == "0":
        return out, 0
    items, failed = [], 0
    for i in range(0, len(ips), 100):
        if i:
            time.sleep(1)  # ip-api 免费版限频 (45次/分), 批间停顿
        for _attempt in range(2):
            try:
                body = json.dumps([{"query": ip, "fields": "query,as,org,city,countryCode"}
                                   for ip in ips[i:i + 100]]).encode()
                req = urllib.request.Request("http://ip-api.com/batch", data=body,
                                             headers={"Content-Type": "application/json"})
                with urllib.request.urlopen(req, timeout=20) as resp:
                    items.extend(json.load(resp))
                break
            except urllib.error.HTTPError as e:
                if e.code == 429 and _attempt == 0:
                    try:
                        _ttl = int(e.headers.get("X-Ttl", "5"))
                    except Exception:
                        _ttl = 5
                    if _ttl > 60:  # 窗口太长不等了, 走降级提示
                        failed += 1
                        break
                    time.sleep(max(1, _ttl) + 1)  # 按 X-Ttl 等限流窗口过再重试
                    continue
                failed += 1
                break
            except Exception:
                failed += 1
                break  # 一批失败不丢其他批次
    try:
        for item in items:
            m = re.match(r"AS(\d+)", item.get("as", ""))
            if m:
                asn = int(m.group(1))
                name = ASN_NAMES.get(asn)
                if not name:
                    org = re.sub(r"[^A-Za-z0-9 ]", "", item.get("org", "")).strip()
                    name = " ".join(org.split()[:2]) or f"AS{asn}"
                # 不拼城市: ip-api 地理库对广播/任播段常标错城市 (东京跳标洛杉矶), 只留组织名
                out[item["query"]] = name
    except Exception:
        pass
    return out, failed

def label(ip):
    if not ip or ip in ("*.*.*.*", "****"):
        return None  # 全打码跳不算段; 本机部分打码 (45.192.*.*) 是终点, 保留总延迟
    try:
        addr = ipaddress.ip_address(ip)
    except Exception:
        # mtr 截断的 IPv6 (如 2620:...:f204:) 解析不了, 也要打码不能原样显示
        if ":" in ip:
            return ":".join(ip.split(":")[:3]) + ":****"
        return ip
    if addr.is_private or addr.is_loopback or addr.is_link_local:
        return None
    low = ip.lower()
    if low.startswith("59.43."):
        return "CN2"  # CN2 网段优先于 ip-api 的 ASN 结果 (59.43 常被查回 AS4134)
    if ip in ASN_MAP:
        return ASN_MAP[ip]
    for pref, name in PREFIXES:
        if low.startswith(pref):
            return name
    if addr.version == 4:
        return ".".join(ip.split(".")[:2]) + ".*"
    return ":".join(addr.exploded.split(":")[:2]) + ":*"

def last_rtt(hops):
    # 总延迟取最后一个有 rtt 的跳 (含打码终点/未达终点的末跳), 不取最后可见段
    for h in reversed(hops or []):
        if h.get("rtt") is not None:
            return h["rtt"]
    return None

def segments(hops):
    segs = []
    for h in hops:
        lab = label(h.get("ip"))
        if lab is None or h.get("rtt") is None:
            continue
        if segs and segs[-1][0] == lab:
            segs[-1] = (lab, h["rtt"])
        else:
            segs.append((lab, h["rtt"]))
    return segs

def mask_hop(ip):
    try:
        addr = ipaddress.ip_address(ip)
    except Exception:
        return ip
    if addr.is_global:
        return ip
    return ".".join(ip.split(".")[:2]) + ".*.*" if addr.version == 4 else ":".join(addr.exploded.split(":")[:3]) + ":****"

def parse_return(path):
    text = open(path, encoding="utf-8", errors="ignore").read()
    hops, ping_avg, ping_loss = [], None, None
    m = re.search(r"(\d+(?:\.\d+)?)% packet loss", text)
    if m:
        ping_loss = float(m.group(1))
    m = re.search(r"min/avg/max[^=]*=\s*[\d.]+/([\d.]+)/", text)
    if m:
        ping_avg = float(m.group(1))
    for line in text.splitlines():
        # mtr -r:  1.|-- host  0.0%  10  1.0  1.1  1.0  1.2  0.1
        mm = re.match(r"\s*\d+\.\|--\s+(\S+)\s+([\d.]+)%\s+\d+\s+[\d.]+\s+([\d.]+)", line)
        if mm and mm.group(1) != "???":
            hops.append({"ip": mask_hop(mm.group(1)), "rtt": float(mm.group(3)),
                         "loss": float(mm.group(2))})
            continue
        # traceroute:  3  host (1.2.3.4)  5.1 ms  /  BusyBox:  3  1.2.3.4  5.1 ms
        mm = re.match(r"\s*\d+\s+\S+\s+\(([0-9a-fA-F.:]+)\)\s+([\d.]+)\s*ms", line)
        if not mm:
            mm = re.match(r"\s*\d+\s+([0-9a-fA-F]*:[0-9a-fA-F.:]+|\d+\.\d+\.\d+\.\d+)\s+([\d.]+)\s*ms", line)
        if mm:
            hops.append({"ip": mask_hop(mm.group(1)), "rtt": float(mm.group(2)), "loss": None})
    return hops, ping_avg, ping_loss

ret_rows = []
idx = os.path.join(DATA, "return-index.tsv")
if os.path.exists(idx):
    for line in open(idx, encoding="utf-8"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) != 5:
            continue
        stack, city, carrier, asn, path = parts
        hops, avg, loss = parse_return(path)
        ret_rows.append({"stack": "IPv" + stack, "city": city, "carrier": carrier,
                         "asn": int(asn), "hops": hops,
                         "ping_avg": avg, "ping_loss": loss})

ASN_MAP, _asn_failed = lookup_asns(go_rows, ret_rows)
def quality(segs, total_ms):
    names = [n for n, _ in segs]
    def has(key):
        return any(n == key or n.startswith(key + " ") for n in names)
    if has("CMIN2"):
        return "精品 CMIN2"
    if has("CN2") and not has("CT-163"):
        return "精品 CN2 GIA"
    if has("CN2"):
        return "优质 CN2 GT"
    if has("CU-9929"):
        return "精品 9929"
    if has("CU-10099"):
        return "优质 10099"
    if "HE" in names and total_ms and total_ms > 180:
        return "疑似绕路 HE"
    for n in ("CT-163", "CU-4837", "CMI"):
        if has(n):
            return "普通 " + n
    return "未知 (国际段 " + "/".join(names[-2:]) + ")" if names else "无数据"

try:
    notes = json.load(open(os.path.join(DATA, "go-notes.json"), encoding="utf-8"))
except Exception:
    notes = []
if _asn_failed:
    notes.append(f"部分跳点 ASN 查询失败/被限流 ({_asn_failed} 批), 已回退内置网段表标骨干名")
ANCHOR_NAME = {"pek": "北京", "sha": "上海", "can": "广州"}
group_anchor = {}
for _p in os.environ.get("CITY_GROUPS", "").split(","):
    if ":" in _p:
        _g, _a = _p.rsplit(":", 1)
        group_anchor[_g] = ANCHOR_NAME.get(_a, _a)
groups = []
for r in go_rows:
    g = r.get("group", r["city"])
    if g not in groups:
        groups.append(g)
if not groups:
    groups = [None]
result = {"schema": 1, "version": os.environ.get("VERSION", ""),
          "generated_at": time.strftime("%Y-%m-%d %H:%M:%S %Z"),
          "notes": notes, "go": go_rows, "return": ret_rows}
if os.environ.get("JSON_FILE"):
    import copy as _copy
    _go = _copy.deepcopy(go_rows)
    for _r in _go:  # JSON 里末三跳同步打码, 内部判定仍用原值
        for _h in _r.get("hops", [])[-3:]:
            if _h.get("ip") and "*" not in _h["ip"]:
                _h["ip"] = "*.*.*.*"
    result["go"] = _go
    _ret = _copy.deepcopy(ret_rows)
    for _r in _ret:  # 回程前三跳靠近本机, JSON 同步打码
        for _h in _r.get("hops", [])[:3]:
            if _h.get("ip") and "*" not in _h["ip"]:
                _h["ip"] = "*.*.*.*"
    result["return"] = _ret
    try:
        with open(os.environ["JSON_FILE"], "w", encoding="utf-8") as f:
            json.dump(result, f, ensure_ascii=False, indent=2)
        print("JSON 已保存:", os.environ["JSON_FILE"])
    except Exception as e:
        print("JSON 保存失败:", e)

print("\n=== 结论摘要 (线路定性仅供参考, 需结合逐跳人工判断) ===")
_has_data = any((segments(r["hops"]) or r.get("tcp_avg") is not None) for r in go_rows) or \
            any((r.get("ping_avg") is not None or segments(r["hops"])) for r in ret_rows)
for n in notes:
    print("注:", n)
for g in groups:
    if g:
        print(f"\n--- {g} ---")
    for stack in ("IPv4", "IPv6"):
        for r in go_rows:
            if r["stack"] != stack or (g and r.get("group", r["city"]) != g):
                continue
            segs = segments(r["hops"])
            total = last_rtt(r["hops"]) if last_rtt(r["hops"]) is not None else r.get("tcp_avg")
            tcp = f' TCP{r["tcp_avg"]:.0f}ms' if r.get("tcp_avg") is not None and segs else ""
            nat_tag = " NAT入口" if r.get("nat") else ""
            if g and r["city"].lower() != g.lower():
                nat_tag += f' (注: {g}无{r["carrier"]}探针, 以最近的 {r["city"]} {r["carrier"]} 补齐)' 
            print(f'{stack} 去程 {r["city"]}{r["carrier"]:<3} {quality(segs, total):<14} '
                  f'{total:.0f}ms{tcp}{nat_tag}' if total is not None else
                  f'{stack} 去程 {r["city"]}{r["carrier"]:<3} 无数据{nat_tag}')
        for r in ret_rows:
            if r["stack"] != stack:
                continue
            if g and group_anchor.get(g) and r["city"] != group_anchor[g]:
                continue
            segs = segments(r["hops"])
            total = r["ping_avg"] if r["ping_avg"] is not None else last_rtt(r["hops"])
            loss = f' 丢包{r["ping_loss"]:.0f}%' if r.get("ping_loss") else ""
            print(f'{stack} 回程 {r["city"]}{r["carrier"]:<3} {quality(segs, total):<14} '
                  f'{total:.0f}ms{loss}' if total is not None else
                  f'{stack} 回程 {r["city"]}{r["carrier"]:<3} 无数据')
compare = os.environ.get("COMPARE_FILE", "")
if compare:
    try:
        old = json.load(open(compare, encoding="utf-8"))
        print(f"\n=== 与 {compare} 对比 (旧 -> 新) ===")
        def totals(rows_list, is_go):
            out = {}
            for r in rows_list:
                segs = segments(r.get("hops", []))
                total = r.get("ping_avg") if (not is_go and r.get("ping_avg") is not None) else last_rtt(r.get("hops", []))
                key = (r["stack"], "去程" if is_go else "回程", r.get("group", ""),
                       r.get("city", ""), r.get("carrier", ""))
                out[key] = total
            return out
        old_t = {**totals(old.get("go", []), True), **totals(old.get("return", []), False)}
        new_t = {**totals(go_rows, True), **totals(ret_rows, False)}
        for key in sorted(set(old_t) & set(new_t)):
            o, n = old_t[key], new_t[key]
            if o is not None and n is not None:
                print(f'{" ".join(key):<28} {o:.0f}ms -> {n:.0f}ms ({n - o:+.0f}ms)')
    except Exception as e:
        print("对比失败:", e)

if not os.environ.get("HTML_FILE"):
    if not _has_data:
        print("警告: 本次一条测量数据都没拿到 (见上方原因), 退出码 3。")
        raise SystemExit(3)
    raise SystemExit(0)

def node(title, sub=""):
    return (f'<div class="node"><div class="t">{html.escape(title)}</div>'
            + (f'<div class="s">{html.escape(sub)}</div>' if sub else "") + "</div>")

def row_html(source, sub, segs, target, total, note=""):
    parts = [node(source, sub)]
    prev = 0.0
    for lab, rtt in segs:
        delta = max(0.0, rtt - prev)
        parts.append(f'<div class="link"><span>+{delta:.0f}ms</span></div>')
        parts.append(node(lab, f"{rtt:.0f}ms"))
        prev = rtt
    parts.append('<div class="link"></div>')
    parts.append(node(target))
    pill = f'<div class="pill">{total}</div>' if total else ""
    note_html = f'<div class="note">{html.escape(note)}</div>' if note else ""
    return f'<div class="row">{"".join(parts)}{pill}</div>{note_html}'

sections = []
for gi, g in enumerate(groups):
    page = []
    for stack in ("IPv4", "IPv6"):
        grows = [r for r in go_rows if r["stack"] == stack and (not g or r.get("group", r["city"]) == g)]
        rrows = [r for r in ret_rows if r["stack"] == stack
                 and (not g or not group_anchor.get(g) or r["city"] == group_anchor[g])]
        if not grows and not rrows:
            continue
        body = [f"<h2>{stack} 去程</h2>"] if grows else []
        for r in grows:
            segs = segments(r["hops"])
            _lr = last_rtt(r["hops"])
            total = f'{_lr:.0f}ms' if _lr is not None else (f'TCP {r["tcp_avg"]:.0f}ms' if r.get("tcp_avg") is not None else "无数据")
            note = ("NAT 入口 · " if r.get("nat") else "") + quality(segs, last_rtt(r["hops"]))
            if g and r["city"].lower() != g.lower():
                note += f' · (注: {g}无{r["carrier"]}探针, 以最近的 {r["city"]} {r["carrier"]} 补齐)' 
            if r.get("tcp_avg") is not None:
                note += f' · TCP 中位数 {r["tcp_avg"]:.0f}ms (丢包 {r.get("tcp_loss") or 0:.0f}%)'
            body.append(row_html(f'{r["city"]} {r["carrier"]}', f'AS{r["asn"]}',
                                 segs, ("NAT入口 " if r.get("nat") else "本机 ") + r["target"], total, note))
        if rrows:
            body.append(f"<h2>{stack} 回程</h2>")
            for r in rrows:
                segs = segments(r["hops"])
                q = quality(segs, r["ping_avg"] if r["ping_avg"] is not None else last_rtt(r["hops"]))
                if r["ping_avg"] is not None:
                    total = f'{r["ping_avg"]:.0f}ms'
                    note = q + (f' · ping 丢包 {r["ping_loss"]:.0f}%' if r["ping_loss"] else "")
                elif segs:
                    total = f'\u2248{last_rtt(r["hops"]):.0f}ms'
                    note = q + " · 锚点未回 ping (多为 ICMP 过滤), 总延迟取 mtr 末可见跳"
                else:
                    total, note = "无数据", q
                body.append(row_html("本机", "", segs,
                                     f'{r["city"]}{r["carrier"]}锚点', total, note))
        page.append("".join(body))
    hidden = "" if gi == 0 else ' style="display:none"'
    sections.append(f'<section class="page" id="page{gi}"{hidden}>' + "".join(page) + "</section>")
tabs = ""
if len(groups) > 1:
    tabs = '<div class="tabs">' + "".join(
        f'<button class="tab{" on" if i == 0 else ""}" onclick="show({i})">{html.escape(g or "")}</button>'
        for i, g in enumerate(groups)) + "</div>"

doc = f"""<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>三网去回程线路图</title>
<style>
body{{background:#0f1420;color:#e8ecf4;font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;margin:0;padding:20px;box-sizing:border-box}}
h1{{font-size:20px;margin:0 0 4px}} h2{{font-size:15px;color:#9fb3d9;margin:22px 0 10px}}
.meta,.note{{color:#8b96ad;font-size:12px}} .note{{margin:-4px 0 10px 4px}}
.row{{display:flex;align-items:center;flex-wrap:nowrap;gap:0;margin:0 0 14px;overflow-x:auto;padding:18px 2px 6px;-webkit-overflow-scrolling:touch}}
.node{{background:#1a2338;border:1px solid #2c3a5c;border-radius:10px;padding:8px 12px;text-align:center;min-width:74px;flex:0 0 auto}}
.node .t{{font-weight:600;font-size:14px}} .node .s{{color:#8b96ad;font-size:11px;margin-top:2px}}
.link{{flex:0 0 44px;height:2px;background:#3d5a99;position:relative;margin:0 2px}}
.link span{{position:absolute;top:-16px;left:50%;transform:translateX(-50%);font-size:11px;color:#7fa6e8;white-space:nowrap}}
.pill{{background:#1f6f43;border-radius:999px;padding:5px 12px;font-weight:700;margin-left:12px;flex:0 0 auto}}
@media (max-width:640px){{body{{padding:14px 10px}}h1{{font-size:18px}}.node{{min-width:62px;padding:7px 9px}}.node .t{{font-size:13px}}.link{{flex-basis:34px}}}}
footer{{color:#8b96ad;font-size:12px;margin-top:24px;line-height:1.7}}
.tabs{{display:flex;gap:8px;flex-wrap:wrap;margin:14px 0 4px}}
.tab{{background:#1a2338;color:#9fb3d9;border:1px solid #2c3a5c;border-radius:999px;padding:7px 16px;font-size:14px;cursor:pointer}}
.tab.on{{background:#1f6f43;color:#fff;border-color:#1f6f43}}
</style></head><body>
<h1>三网去回程线路图</h1>
<div class="meta">{html.escape(result["generated_at"])} · route-test {html.escape(result["version"])} · 本机 IP 已打码{"".join("<br>注: " + html.escape(n) for n in notes)}</div>
{tabs}{"".join(sections) if sections else "<p>没有可绘制的数据。</p>"}
<footer>去程由 Globalping 国内探针实测, 回程由本机实测 (非替身探针)。<br>
段间 +xx ms 为 traceroute/mtr 逐跳往返延迟差的近似值, 不是单程延迟; 总延迟为往返值。<br>
锚点 ping 丢包多为 ICMP 过滤/限速, 不等于 TCP 丢包。不同时段结果会有差异。</footer>
<script>function show(i){{document.querySelectorAll(".page").forEach(function(p,j){{p.style.display=j===i?"":"none"}});document.querySelectorAll(".tab").forEach(function(t,j){{t.classList.toggle("on",j===i)}})}}</script>
</body></html>"""
try:
    with open(os.environ["HTML_FILE"], "w", encoding="utf-8") as f:
        f.write(doc)
    print("图形化线路图已保存:", os.environ["HTML_FILE"])
    if os.environ.get("SHARE") == "1":
        try:
            import uuid
            boundary = uuid.uuid4().hex
            payload = open(os.environ["HTML_FILE"], "rb").read()
            body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; "
                    f"filename=\"wheredirunoffto-日期时间.html\"\r\nContent-Type: text/html\r\n\r\n").encode() \
                   + payload + f"\r\n--{boundary}--\r\n".encode()
            req = urllib.request.Request("https://temp.sh/upload", data=body,
                                         headers={"Content-Type": f"multipart/form-data; boundary={boundary}",
                                                  "User-Agent": "route-test"})
            with urllib.request.urlopen(req, timeout=30) as resp:
                link = resp.read().decode().strip()
            print("线路图链接 (约3天过期, 有链接的人都能看, 图里 IP 已打码):")
            print(link)
        except Exception as e:
            print("上传 temp.sh 失败:", e, "(文件仍在本地, 可下载后用浏览器打开)")
    else:
        print("查看: 把该文件下载到手机/电脑用浏览器打开 (如 Termini 右上角文件夹图标下载); 或加 --share 生成链接。")
except Exception as e:
    print("图形化线路图保存失败:", e)
if not _has_data:
    print("警告: 本次一条测量数据都没拿到 (见上方原因), 退出码 3。")
    raise SystemExit(3)
PYEOF
SUMMARY_EXIT=$?
else
SUMMARY_EXIT=0
fi

echo
echo "=== 完成 ==="
[ "$NO_TRACE" = "1" ] && echo "已清除本机文件; shell 历史脚本删不掉, 退出前执行: history -c; history -w  (再 exit)"
echo "判读提醒: 去程 traceroute 总延迟是往返值, 不是单程;"
echo "锚点 ping 100% 丢包多为 ICMP 过滤, 看 mtr 末可见跳; ICMP 丢包不等于 TCP 丢包。"
[ "${SUMMARY_EXIT:-0}" = 0 ] || exit "$SUMMARY_EXIT"
