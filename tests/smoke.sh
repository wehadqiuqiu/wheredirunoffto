#!/bin/sh
# 离线冒烟测试: stub ip/ping/mtr, 不发真实测量。用法: sh tests/smoke.sh
set -eu
cd "$(dirname "$0")/.."
sh -n route-test.sh
sh route-test.sh --version
sh route-test.sh --help >/dev/null
if sh route-test.sh --bogus 2>/dev/null; then echo "FAIL: 未知参数应报错"; exit 1; fi
if sh route-test.sh --tcp-port abc 2>/dev/null; then echo "FAIL: 非数字端口应报错"; exit 1; fi
if sh route-test.sh --return-only --return-cities xxx 2>/dev/null; then echo "FAIL: 未知回程城市应报错"; exit 1; fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/bin"
cat > "$TMP/bin/ip" <<'EOF'
#!/bin/sh
case "$*" in
*"-6"*) exit 1 ;;
*"route get"*) echo "1.1.1.1 via 10.10.2.1 dev eth0 src 10.10.2.67" ;;
*"addr show"*) echo "    inet 10.10.2.67/24 scope global eth0" ;;
esac
EOF
cat > "$TMP/bin/ping" <<'EOF'
#!/bin/sh
echo "10 packets transmitted, 10 received, 0% packet loss"
echo "rtt min/avg/max/mdev = 30.0/35.0/40.0/1.0 ms"
EOF
cat > "$TMP/bin/mtr" <<'EOF'
#!/bin/sh
echo "  1.|-- 10.10.2.1  0.0%  10  1.0  1.1  1.0  1.2  0.1"
echo "  2.|-- 59.43.1.1  0.0%  10  30.0  35.0  30.0  40.0  0.1"
EOF
chmod +x "$TMP/bin/"*
PATH="$TMP/bin:$PATH" sh route-test.sh --return-only --json="$TMP/out.json" --html="$TMP/out.html" > "$TMP/log.txt"
grep -q "结论摘要" "$TMP/log.txt"
grep -q '"schema": 1' "$TMP/out.json"
test -s "$TMP/out.html"
if grep -q '59\.43\.1\.1' "$TMP/log.txt" "$TMP/out.json"; then echo "FAIL: 回程前三跳未打码"; exit 1; fi
PATH="$TMP/bin:$PATH" sh route-test.sh --return-only --quick --compare "$TMP/out.json" > /dev/null
if sh route-test.sh --go-only --return-only 2>/dev/null; then echo "FAIL: 冲突参数应报错"; exit 1; fi
PATH="$TMP/bin:$PATH" sh route-test.sh --return-only --return-all --quick --json="$TMP/all.json" > /dev/null
grep -q '北京' "$TMP/all.json" && grep -q '上海' "$TMP/all.json" && grep -q '广州' "$TMP/all.json"
# 去程离线测试: stub curl 冒充 Globalping (探针列表/创建/轮询), 不发真实测量
mkdir "$TMP/gobin"
cat > "$TMP/gobin/ip" <<'EOF'
#!/bin/sh
case "$*" in
*"-6"*) exit 1 ;;
*"route get"*) echo "1.1.1.1 via 45.192.1.1 dev eth0 src 45.192.1.2" ;;
*"addr show"*) echo "    inet 45.192.1.2/24 scope global eth0" ;;
esac
EOF
cat > "$TMP/gobin/curl" <<'EOF'
#!/bin/sh
url=""
for a in "$@"; do case "$a" in http*) url="$a" ;; esac; done
case "$url" in
*/v1/probes)
  echo '[{"location":{"country":"CN","city":"Guangzhou","asn":9808,"network":"CM","latitude":23.1,"longitude":113.3},"tags":[]},{"location":{"country":"CN","city":"Guangzhou","asn":4134,"network":"CT","latitude":23.1,"longitude":113.3},"tags":[]},{"location":{"country":"CN","city":"Guangzhou","asn":4837,"network":"CU","latitude":23.1,"longitude":113.3},"tags":[]}]' ;;
*/v1/measurements)
  body=$(cat)
  case "$body" in *'"type": "ping"'*) printf '{"id":"tcp1"}\n200' ;; *) printf '{"id":"tr1"}\n200' ;; esac ;;
*/v1/measurements/tcp1)
  printf '{"status":"finished","results":[{"probe":{"city":"Guangzhou","asn":9808,"network":"CM"},"result":{"status":"finished","stats":{"avg":66,"loss":0},"timings":[{"rtt":66}]}}]}\n200' ;;
*/v1/measurements/*)
  printf '{"status":"finished","results":[{"probe":{"city":"Guangzhou","asn":9808,"network":"CM"},"result":{"status":"finished","rawOutput":"1 59.43.1.1 90ms\\n2 2.1.192.45.example 180ms","hops":[{"resolvedAddress":"59.43.1.1","timings":[{"rtt":90}]},{"resolvedAddress":"45.192.1.2","timings":[{"rtt":180}]}]}}]}\n200' ;;
esac
EOF
chmod +x "$TMP/gobin/"*
PATH="$TMP/gobin:$PATH" sh route-test.sh --go-only --city 广州 --json="$TMP/go.json" > "$TMP/golog.txt"
grep -q "180ms" "$TMP/golog.txt"
grep -q "精品 CN2 GIA" "$TMP/golog.txt"
if grep -q "45.192.1.2" "$TMP/golog.txt"; then echo "FAIL: 去程本机 IP 泄漏"; exit 1; fi
if grep -q "2.1.192.45" "$TMP/golog.txt"; then echo "FAIL: 倒序反向域名泄漏"; exit 1; fi
grep -q '"go"' "$TMP/go.json"
if grep -q '59\.43\.1\.1' "$TMP/go.json"; then echo "FAIL: 去程 JSON 末三跳未打码"; exit 1; fi
python3 tests/regression.py
echo "smoke ok"
