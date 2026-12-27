# Contributing

欢迎 issue / PR。改之前请注意几条硬规矩:

- **POSIX sh**: 脚本要在 Alpine ash / BusyBox 上跑, 不要 bash 语法 (`[[ ]]`、数组、进程替换都不行)。改完 `sh -n route-test.sh` + `sh tests/smoke.sh` 必须过。
- **小内存**: nat 小鸡可能只有 128MB, 不要加常驻大内存逻辑; 并行度已有低内存收敛, 别绕开。
- **隐私打码**: 本机 IP、私网跳点在文本/JSON/HTML/doctor 输出里必须打码; token 只进请求头, 永不打印。新增输出路径时先想这条。
- **只读默认**: 默认不装软件、不改配置; 只有 `--bootstrap` 显式开启才装依赖。
- **中英同步**: 改 README.md 必须同步 README.en.md, 反之亦然; 参数表与 `--help` 对齐。
- **版本**: 行为变化 bump `VERSION` 并在 CHANGELOG.md 顶部加一条。

提 bug 时请附 `--doctor` 输出 (已打码) 和完整命令; 不要贴未打码的 IP / token。
