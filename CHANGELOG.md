# Changelog

## v0.16.1
- 单城模式三网探针不全时自动从其他城市补齐缺的运营商, 备注来源城市

## v0.16.0
- 终端运行时弹城市选项 a)北京 b)上海 c)广州 d)武汉 e)重庆 f)五地区全测; 选单城则去程只用该城三网探针 (最多3个)、回程锚点同城 (武汉/重庆无锚点用广州); 也可 --city 广州 直接指定, 管道/自动化不弹

## v0.15.1
- 跳点标签去掉 ip-api 城市前缀 (地理库把东京跳标成洛杉矶/新加坡, 误导判读), 只留组织名

## v0.15.0
- Globalping 创建/查询测量改 curl (urllib 偶发断连/截断致去程全灭); 跳点地址为空时不再崩掉整段去程

## v0.14.1
- 探针列表改 curl/wget 拉取: urllib 拉 2.4MB 列表偶发截断 (IncompleteRead), 导致去程整段被跳过只剩回程

## v0.14.0
- AWS 等云机网卡私网 IP 时, 从云元数据 (169.254.169.254) 取公网 IPv4 测去程 (此前误判 NAT 跳过去程)

## v0.13.1
- 只测回程时 HTML 不再留空的去程标题; mtr 截断的 IPv6 跳点在图里打码

## v0.13.0
- 新增 --share: 线路图上传 temp.sh 生成链接 (手机点开看, 约3天过期; 默认不上传, 图里 IP 已打码)

## v0.12.1
- HTML 保存后提示下载到本地用浏览器打开 (此前只说已保存, 手机终端里看不了)
- mtr 输出的 HOST 主机名打码

## v0.12.0
- 参数先行校验: --regions 空、--probes 格式错、--compare 文件不存在、输出路径写不了, 立刻报错退出 (此前测完才发现/照样报完成)

## v0.11.1
- 隐私: doctor 源地址打码; 回程文本/JSON/HTML 里私网跳点打码 (此前 doctor 与回程首跳会露完整私网 IP)

## v0.11.0
- 全无数据时警告并以退出码 3 结束 (此前照样报完成、退出码 0)
- ping 权限提示只说一次; 去程打印探针覆盖 (地区/运营商)
- doctor 输出人话化, 缺 mtr/traceroute 给安装命令

## v0.10.0
- 新增 --return-all：回程北京+上海+广州三城全测（默认仍只测广州）

## v0.9.0
- --go-only 与 --return-only 同用直接报错；mktemp 失败有兜底
- 自定义探针 Xi'an 不再变 Xi'An；TCP 统计缺字段不崩
- 摘要 0.x ms 不再误报无数据

## v0.8.0
- 地区/自定义探针/回程城市去重，自定义探针英文城市名规范化
- 跳点 ASN 查询分批查全部（此前只查前 100 个）
- HTML 显示版本号

## v0.7.0
- 探针运营商优先顺序按地区轮换，五地区 collectively 覆盖三网
- 测量完成但结果失败/无逐跳时也换同城同运营商探针重试
- JSON 增加 schema/version 字段；HTML 显示 notes（NAT 跳过原因等）
- mtr/traceroute 加总超时兜底

## v0.6.0
- 修 --help 截断、管道运行 help 为空
- BusyBox traceroute 裸 IP 逐跳解析
- Globalping 429/5xx 重试退避，poll 间隔 3s
- --bootstrap 核心依赖任一缺失即装；doctor 源地址回退
- --source4 范围与 --return-cities 校验；信号 trap

## v0.5.0
- --bootstrap 显式开启才用 apk/apt 装依赖

## v0.4.0
- POSIX sh（Alpine ash 可跑）、--doctor 体检、小内存并行收敛

## v0.3.0
- NAT 自动识别、TCP traceroute 打映射外部端口、--nat/--nat4/--nat6

## v0.2.0
- 修跳点 ASN 查询静默失败、JSON 本机 IP 打码、--version
