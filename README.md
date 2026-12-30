# wheredirunoffto

中文 | [English](README.en.md)

> 我超，我鸡跑哪了？  
> where'd it run off to  
> — quick, grab it!

![IPv4 线路图示例](example-v4.svg)

![IPv6 线路图示例](example-v6.svg)

双栈三网去回程测试：在 VPS 本机运行，测 IPv4 + IPv6 双栈到国内三网（电信 / 联通 / 移动）的去程和回程，自动生成图形化线路图。

- **去程**：调用 [Globalping](https://globalping.io) 国内探针对本机 IP 做 traceroute。终端运行时弹城市选项（北京/上海/广州/武汉/重庆/其他城市，可多选，默认广州），自动从当前在线探针里挑三网家宽探针（排除机房探针），每城一套三网来回程、按城市分页，缺哪网从最近城市补齐并备注；非终端运行默认五地区。探针会上下线，脚本每次运行实时选，不写死某个探针。
- **回程**：本机 `ping` + `mtr`/`traceroute` 到三网锚点（NextTrace 维护，分别落在电信 163、联通 4837、移动 CMNET）。默认广州，可选北京 / 上海 / 广州任意组合。
- 默认只读测试：不安装软件、不改配置 / 防火墙 / sysctl / qdisc、不重启服务（只有显式加 `--bootstrap` 才装依赖）。
- 加 `--html` 会额外生成自包含的图形化线路图（节点 + 连线 + 段间延迟 + 总延迟），浏览器打开即可看、截图分享；加 `--share` 会上传到 temp.sh 生成链接（约 3 天过期，手机点开看；默认不上传），不依赖任何外部资源。
- 输出里本机 IP 与私网跳点已打码（文本/JSON/HTML/doctor 都一样），本机主机名不打印。去程原始输出中，中间及附近跳点的反向域名可能出现；本机和末 3 跳的 IP（含域名中常见的 IP 写法）会打码，回程前 3 跳同样打码。注意：去程原理上需要把本机完整 IP 发给 Globalping API 才能让探针测它；跳点 ASN 查询会把公网跳点 IP 经明文 HTTP 发给 ip-api.com（本机 IP 不发，`--no-asn` 可关，关了只靠内置网段表标骨干名）。

## 用法

带线路图链接 (推荐):

```bash
bash <(curl -Ls https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh) --share | tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"
```

纯文本版 (不上传任何东西):

```bash
bash <(curl -Ls https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh) | tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"
```

或克隆仓库：

```bash
git clone https://github.com/wehadqiuqiu/wheredirunoffto.git
cd wheredirunoffto
chmod +x route-test.sh
./route-test.sh | tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"
```

全测约 2–3 分钟（回程城市选得越多越久），中途别中断。可选参数：

```bash
./route-test.sh                 # 默认自动: 双栈测双栈, 单栈只测有的那栈
./route-test.sh --stack dual    # 强制双栈
./route-test.sh --stack 6       # 只测 IPv6 (同 --ipv6-only)
./route-test.sh --stack 4       # 只测 IPv4 (同 --ipv4-only)
./route-test.sh --go-only       # 只测去程
./route-test.sh --return-only   # 只测回程

./route-test.sh --city 广州,桂林 # 选城市可多选 (也可 --city ac; 终端运行时弹 a-f 选项, 默认广州)
./route-test.sh --regions 北京,上海,成都
                                # 自定义去程地区 (中英文都行)
./route-test.sh --probes Beijing:9808,Shanghai:4837,Chongqing:4134
                                # 自定义去程探针 (城市:ASN, 优先级最高)
./route-test.sh --return-cities pek,sha,can
                                # 回程锚点城市: pek北京 sha上海 can广州 (默认 can)
./route-test.sh --return-all    # 回程三城全测 (北京+上海+广州)
./route-test.sh --target4 203.0.113.10 --target6 2001:db8::1
                                # NAT / 多 IP 时手动指定去程目标
./route-test.sh --html          # 额外生成图形化线路图 wheredirunoffto-日期时间.html
./route-test.sh --share         # 线路图上传 temp.sh 生成链接 (手机点开看, 约3天过期)
./route-test.sh --no-trace      # 跑完删 wheredirunoffto-日期时间.txt/线路图/JSON, 本机不留文件
./route-test.sh --json=result.json  # 额外保存结构化结果 JSON
./route-test.sh --quick             # 快速模式: 只测 TCP 延迟 + 回程 ping, 不做逐跳
./route-test.sh --compare old.json  # 与上次 --json 结果对比延迟变化
./route-test.sh --tcp-port 8443     # 去程 TCP 延迟测的端口 (默认 443, 节点端口不是 443 时改这个)
./route-test.sh --no-tcp            # 不测 TCP 延迟
./route-test.sh --no-asn            # 不查跳点 ASN (默认查 ip-api 标骨干网名)
./route-test.sh --source4 203.0.113.10 --source6 2001:db8::1
                                    # 回程绑定源地址 (双网卡/多 IP 时测节点实际出口)
./route-test.sh --help              # 完整用法
./route-test.sh --version           # 打印版本
./route-test.sh --doctor            # 环境体检 (依赖/权限/出站/NAT 形态)
./route-test.sh --bootstrap         # 缺核心依赖时用 apk/apt 安装 (显式开启才装)
./route-test.sh --nat4              # 强制 IPv4 按 NAT 处理 (--nat6/--nat 同理)
./route-test.sh --list-probes   # 看当前国内三网可用探针
./route-test.sh --dry-run       # 只看将选用的探针, 不发测量
```

也可以用环境变量 `ROUTE_TEST_REGIONS` / `ROUTE_TEST_PROBES` / `ROUTE_TEST_RETURN_CITIES`，参数优先。

依赖：`python3`（核心）、`ip`、`ping`；`mtr` 或 `traceroute` 有一个即可，没有也能跑（回程只剩 ping）。脚本是 POSIX sh，Alpine/BusyBox 的 ash 能直接跑，不需要 bash。也可以先跑 `--doctor` 体检：查依赖、ping 权限、出站 HTTPS 是否通、本机是公网还是 NAT 形态，并给出 apk/apt 安装命令（脚本本身不自动安装）。

## 选城市怎么测 (重要)

- 终端运行会先弹菜单: a)北京 b)上海 c)广州 d)武汉 e)重庆 f)其他城市…，**可多选** (如输入 `ac` = 北京+广州)，直接回车默认广州。带 `| tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"` 也会弹 (菜单走 /dev/tty)。不想交互就用 `--city 广州,桂林` 或 `--city ac`。非终端 (管道/定时任务) 不弹菜单，默认五地区。
- **选几座城市就测几套**: 每座城市各自一套完整的三网去程 + 三网回程 (双栈)，不是几座城市凑一套。线路图按城市分页，顶部标签切换；文本摘要也按城市分段。
- **去程探针**: 每座城市优先用本城三网家宽探针。某城缺哪家运营商，就按距离找**最近城市**的同运营商探针补齐 (不同城市没关系)，补齐备注写在每条线路下面 (线路图和文本摘要都有)，如「(注: Nanning无电信探针, 以最近的 Guilin 电信 补齐)」。选中的城市当前一个探针都没有，也会整套补齐成页，不会跳过。
- **探针单栈/失败重试**: 有些探针只有 IPv4 或只有 IPv6，另一栈测不了 (Globalping 返回 422 等)。某条无结果时脚本按距离依次换最近的同运营商探针重试 (最多 3 次)，实在补不上会在摘要和线路图顶部备注缺哪条，不会静默少一条。
- **回程锚点只有京/沪/穗**: NextTrace 锚点只有北京/上海/广州三城。每座选中城市的回程用就近锚点 (如桂林/南宁/武汉/重庆用广州，杭州/南京用上海，天津/济南用北京)，图里写的是锚点城市。回程是本机真测，不是替身探针近似。
- **测量次数与限额**: 一座城市双栈 = 12 条去程测量 (3 探针 × 双栈 × traceroute+TCP, 重试另计)，城市选得越多越久。Globalping 匿名限额 250 tests/小时，短时间反复跑多城市可能撞限额，撞了会备注缺失；可设 `GLOBALPING_TOKEN` 提高到 500，或等一小时再跑。

## 会不会留痕

- **机器上基本不留**: 不装软件、不改配置/防火墙/sysctl、不重启服务 (`--bootstrap` 显式开启才装依赖)；临时目录退出自动删除，中断也删。默认只留 tee 写的 `wheredirunoffto-日期时间.txt` 和 `--share/--html` 的 `wheredirunoffto-日期时间.html`；输出文件名都带日期时间，不覆盖已有文件；加 `--no-trace` 跑完只删本次运行产生的文件 (含 JSON)，已有文件不动。shell 历史里的命令脚本删不掉 (子进程管不了父 shell)，退出 SSH 前自己执行 `history -c; history -w` 再 `exit`；SSH 登录本身在系统日志 (auth.log/journal) 里有记录，那是系统留的、删它要 root 且不建议。
- **网络上躲不掉的**: 去程必须把本机完整 IP 发给 Globalping (探针要知道测谁)，它平台上有测量记录；跳点 ASN 查询把公网跳点 IP 经明文 HTTP 发给 ip-api.com (本机 IP 不发，`--no-asn` 可关)；`--share` 把打码后的线路图上传 temp.sh，链接约 3 天过期、拿到链接的人都能看，不加就不上传。不想让 Globalping 知道 IP，只能 `--return-only` 只测回程。
- 商家/机房侧只是正常 ping/traceroute 流量，没有额外痕迹。

## 关于nat小鸡的用法

- nat 小鸡一般只有一个共享的公网入口 IP 加几个映射端口，本机拿到的是私网地址，很多还是单栈。自动取到的地址不是公网 IP 时去程会跳过并提示（摘要里注明原因），这是对的，不要把商家网关的线路当机器本身的；回程照常测。少数带公网 IPv6 的，IPv6 那栈正常测。
- 小内存机器一条命令搞定依赖加体检：`wget -qO- https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh | sh -s -- --bootstrap --doctor`（`--bootstrap` 显式开启才用 apk/apt 装 python3 等依赖，默认不装、不改配置）。Alpine 没 curl 时可用 wget 拉脚本：`wget -qO- https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh | sh -s -- --doctor`（wget 报证书错误先 `apk add ca-certificates curl`）。
- 想测 IPv4 去程：`--target4` 填商家给的**公网入口 IP**，`--tcp-port` 填**映射后的外部端口**（不是机器内部端口，也不是默认 443）。脚本会自动识别 NAT 并改用 TCP traceroute 打映射端口穿 NAT，结果标「NAT入口」。例：`./route-test.sh --target4 商家公网入口IP --tcp-port 映射外部端口 --html`。
- 本机地址看着像公网但端口是共享的（商家 1:1 映射类），用 `--nat4` / `--nat6` / `--nat` 强制按 NAT 处理。
- 没映射端口就别测去程：ICMP 只能测到商家网关。回程不受 NAT 影响，照常测；容器没给 ping 权限时脚本会明确提示，那是权限问题不是线路问题。

## 输出

- 文本末尾有**结论摘要表**：每条线路的方向/城市/运营商/线路定性（精品 CMIN2、CN2 GIA、9929 / 优质 CN2 GT / 普通 163、4837、CMI / 疑似绕路 HE）/延迟/丢包，截图发群截这一段就够。定性按跳点 ASN 序列判定，仅供参考。
- 去程并行测量，双栈约 1–2 分钟；TCP 延迟测 5 包取中位数并报抖动。
- 回程除小包 ping 外加一组大包 ping（1472B/1452B），大包不通或延迟异常多为 MTU/QoS 问题。
- 探针失败按距离换最近的同运营商探针重试 (最多 3 次)；跳点标骨干网名（如 NTT、HE、CMI），绕路一眼可见。
- 线路定性含联通 10099 优质档；证据不足标「未知」不硬猜。跳点标签只留骨干网名、不拼城市 (地理库对广播段常标错城市，看着像绕路)。

一条测量数据都没拿到时脚本以退出码 3 结束（方便脚本/CI 判断），正常拿到数据为 0。

## 判读提醒

- 去程 traceroute 的总延迟是**往返值**，不是单程，不要和回程延迟相加。
- 锚点 ping 100% 丢包多为 ICMP 过滤，看 mtr 末可见跳的延迟，不要直接判不通。
- ICMP 丢包不等于 TCP 丢包，锚点和中间路由器常对 ICMP 限速；要判真实丢包看业务 TCP 表现。
- 不同时段线路表现差别很大，空闲时段好看不代表晚高峰，建议晚高峰再跑一次对比。
- 探针是别人家宽带，单次结果有偶然性；某城没探针时从最近城市补齐并备注，可用 `--list-probes` 看当前有哪些。

## 开发

- 离线冒烟测试：`sh tests/smoke.sh`（stub ip/ping/mtr，不发真实测量）。
- 版本变化见 [CHANGELOG.md](CHANGELOG.md)，许可证 MIT。

## 实测环境

- 真机跑通: Debian 13、Ubuntu 24.04 (双栈 VPS, 含 mawk)
- 模拟验证: Alpine ash/BusyBox、NAT 小鸡 (私网单栈)、纯 IPv6、极小内存 (113MB)
- 未实测: 纯 IPv6 真机、shlii-IT 等具体 NAT 机型, 欢迎回报
