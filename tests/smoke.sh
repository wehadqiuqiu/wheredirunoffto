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
PATH="$TMP/bin:$PATH" sh route-test.sh --return-only --quick --compare "$TMP/out.json" > /dev/null
if sh route-test.sh --go-only --return-only 2>/dev/null; then echo "FAIL: 冲突参数应报错"; exit 1; fi
PATH="$TMP/bin:$PATH" sh route-test.sh --return-only --return-all --quick --json="$TMP/all.json" > /dev/null
grep -q '北京' "$TMP/all.json" && grep -q '上海' "$TMP/all.json" && grep -q '广州' "$TMP/all.json"
python3 tests/regression.py
echo "smoke ok"
