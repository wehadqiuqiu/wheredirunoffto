# 双栈三网去回程测试脚本

在 VPS 本机运行，测 IPv4 + IPv6 双栈的三网去程和回程。

- **去程**：调用 Globalping 国内探针 对本机 IP 做 traceroute。默认 5 个常见地区（北京 / 上海 / 广州 / 武汉 / 重庆），每地区自动从当前在线探针里挑三网家宽探针（排除机房探针），最多 2 个、优先不同运营商。探针会上下线，脚本每次运行实时选，不写死。
- **回程**：本机 `ping` + `mtr`/`traceroute` 到广州三网锚点（NextTrace 维护，分别落在电信 163、联通 4837、移动 CMNET）。
- 只读测试：不安装软件、不改配置/防火墙/sysctl/qdisc、不重启服务。
- 输出里本机 IP 已打码。注意：去程原理上需要把本机完整 IP 发给 Globalping API 才能让探针测它。

## 用法

```bash
bash <(curl -Ls https://raw.githubusercontent.com/qiuqiu-com/not/main/route-test.sh) | tee result.txt
```

或克隆仓库：

```bash
git clone https://github.com/qiuqiu-com/not.git
cd not
chmod +x route-test.sh
./route-test.sh | tee result.txt
```

全测约 2–3 分钟，中途别中断。可选参数：

```bash
./route-test.sh --ipv6-only    # 只测 IPv6
./route-test.sh --ipv4-only    # 只测 IPv4
./route-test.sh --go-only      # 只测去程
./route-test.sh --return-only  # 只测回程
```

依赖：`python3`、`ip`（iproute2）、`ping`；`mtr` 或 `traceroute` 有一个即可，没有也能跑（回程只剩 ping）。

## 判读提醒

- 去程 traceroute 的总延迟是**往返值**，不是单程，不要和回程延迟相加。
- 锚点 ping 100% 丢包多为 ICMP 过滤，看 mtr 末可见跳的延迟，不要直接判不通。
- ICMP 丢包（如电信 v4 的 30%）不等于 TCP 丢包，锚点和中间路由器常对 ICMP 限速。
- 中午测好看不代表晚高峰，建议 21:00 左右再跑一次对比。
