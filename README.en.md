# wheredirunoffto

[中文](README.md) | English

> 我超，我鸡跑哪了？  
> where'd it run off to  
> — quick, grab it!

![IPv4 route map example](example-v4.svg)

![IPv6 route map example](example-v6.svg)

Dual-stack route test for China's three major carriers: run it on your VPS to measure both directions (inbound and return) over IPv4 + IPv6 to China Telecom / China Unicom / China Mobile, with an auto-generated graphical route map.

- **Inbound**: [Globalping](https://globalping.io) probes inside mainland China traceroute to your machine. On a TTY it prompts for cities (Beijing / Shanghai / Guangzhou / Wuhan / Chongqing / more, multi-select, Guangzhou by default) and picks residential three-carrier probes (datacenter probes excluded), each city gets its own page with full three-carrier go+return, filling any missing carrier from the nearest city with a note; non-TTY runs default to five regions. Probes come and go, so selection happens live on every run — nothing is hardcoded.
- **Return**: your machine runs `ping` + `mtr`/`traceroute` to carrier anchors maintained by NextTrace (landing on Telecom 163, Unicom 4837, Mobile CMNET). Guangzhou by default; Beijing / Shanghai / Guangzhou in any combination.
- Read-only by default: installs nothing, changes no config / firewall / sysctl / qdisc, restarts no services (only an explicit `--bootstrap` installs dependencies).
- `--html` additionally generates a self-contained graphical route map (nodes + links + per-segment latency + total), viewable in any browser and easy to screenshot, with no external resources; add `--share` to upload it to temp.sh for a link (expires in ~3 days, handy on a phone; nothing is uploaded by default).
- Your IP and private hop addresses are masked in all output (text/JSON/HTML/doctor), and your hostname is never printed. Reverse-DNS names of intermediate and nearby hops may appear in raw inbound output; your address and the last 3 hops are masked, including common IP forms inside hostnames; the first 3 return hops are masked too. Note: inbound measurement necessarily sends your full IP to the Globalping API so probes can measure it; hop ASN lookup sends public hop IPs to ip-api.com over plaintext HTTP (your own IP is not sent; `--no-asn` disables it, leaving only the built-in prefix table).

## Usage

With route-map link (recommended):

```bash
bash <(curl -Ls https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh) --share | tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"
```

Plain text only (uploads nothing):

```bash
bash <(curl -Ls https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh) | tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"
```

Or clone the repo:

```bash
git clone https://github.com/wehadqiuqiu/wheredirunoffto.git
cd wheredirunoffto
chmod +x route-test.sh
./route-test.sh | tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"
```

A full run takes about 2–3 minutes (more return cities, longer); don't interrupt it. Options:

```bash
./route-test.sh                 # auto: dual-stack machines test both, single-stack only what's there
./route-test.sh --stack dual    # force dual-stack
./route-test.sh --stack 6       # IPv6 only (same as --ipv6-only)
./route-test.sh --stack 4       # IPv4 only (same as --ipv4-only)
./route-test.sh --go-only       # inbound only
./route-test.sh --return-only   # return only

./route-test.sh --city Guangzhou,Guilin # cities, multi-select (or --city ac; interactive a-f prompt on a TTY, Guangzhou default)
./route-test.sh --regions Beijing,Shanghai,Chengdu
                                # custom inbound regions (Chinese or English)
./route-test.sh --probes Beijing:9808,Shanghai:4837,Chongqing:4134
                                # custom inbound probes (city:ASN, highest priority)
./route-test.sh --return-cities pek,sha,can
                                # return anchor cities: pek Beijing, sha Shanghai, can Guangzhou (default can)
./route-test.sh --return-all    # return test to all three cities (Beijing + Shanghai + Guangzhou)
./route-test.sh --target4 203.0.113.10 --target6 2001:db8::1
                                # manually set inbound target (NAT / multi-IP)
./route-test.sh --html          # also generate graphical route map wheredirunoffto-YYYYMMDD-HHMMSS.html
./route-test.sh --share         # upload route map to temp.sh for a link (~3 days)
./route-test.sh --no-trace      # delete wheredirunoffto-YYYYMMDD-HHMMSS.txt/map/JSON on exit, leave no files
./route-test.sh --json=result.json  # also save structured JSON result
./route-test.sh --quick             # quick mode: TCP latency + return ping only, no per-hop
./route-test.sh --compare old.json  # compare latency against a previous --json result
./route-test.sh --tcp-port 8443     # port for inbound TCP latency (default 443; change if your node isn't on 443)
./route-test.sh --no-tcp            # skip TCP latency
./route-test.sh --no-asn            # skip hop ASN lookup (default: ip-api labels backbone)
./route-test.sh --source4 203.0.113.10 --source6 2001:db8::1
                                    # bind return source address (multi-NIC / multi-IP)
./route-test.sh --help              # full usage
./route-test.sh --version           # print version
./route-test.sh --doctor            # environment check (deps/permissions/outbound/NAT shape)
./route-test.sh --bootstrap         # install missing core deps via apk/apt (explicit opt-in only)
./route-test.sh --nat4              # force IPv4 NAT handling (--nat6/--nat likewise)
./route-test.sh --list-probes   # list currently available carrier probes in China
./route-test.sh --dry-run       # show which probes would be picked, no measurement
```

Environment variables `ROUTE_TEST_REGIONS` / `ROUTE_TEST_PROBES` / `ROUTE_TEST_RETURN_CITIES` also work; flags take priority.

Dependencies: `python3` (core), `ip`, `ping`; one of `mtr` or `traceroute` is enough, and it still runs without either (return path falls back to ping only). The script is POSIX sh and runs directly under Alpine/BusyBox ash — no bash needed. Or run `--doctor` first: it checks dependencies, ping permission, outbound HTTPS, and whether the machine is public-IP or NAT, and prints the apk/apt install command (the script itself never auto-installs).

## How city selection works (important)

- On a TTY it prompts first: a) Beijing b) Shanghai c) Guangzhou d) Wuhan e) Chongqing f) more cities… **Multi-select** (e.g. `ac` = Beijing+Guangzhou); Enter defaults to Guangzhou. The prompt works with `| tee "wheredirunoffto-$(date +%Y%m%d-%H%M%S).txt"` too (it talks to /dev/tty). For non-interactive use, pass `--city Guangzhou,Guilin` or `--city ac`. Non-TTY runs (pipes/cron) skip the prompt and default to five regions.
- **Each selected city gets its own full set**: three-carrier inbound + three-carrier return (dual-stack) per city — cities are not merged into one set. The route map is paged by city with tabs on top; the text summary is grouped by city too.
- **Inbound probes**: each city prefers its own residential three-carrier probes. If a carrier is missing locally, the **nearest city's** probe of that carrier fills in (a different city is fine) with the fill note under each route (both on the map and in the text summary), e.g. "(note: Nanning has no Telecom probe, filled from nearest Guilin)". A selected city with no probes at all still gets a full page via fills.
- **Single-stack probes / retries**: some probes are IPv4-only or IPv6-only and cannot measure the other stack (Globalping returns 422 etc.). When a measurement yields nothing, the script retries with the next-nearest same-carrier probes (up to 3), and anything still missing is noted in the summary and on the map — never silently dropped.
- **Return anchors are only Beijing/Shanghai/Guangzhou**: NextTrace anchors exist in just those three cities. Each selected city's return path uses the nearest anchor (Guilin/Nanning/Wuhan/Chongqing → Guangzhou, Hangzhou/Nanjing → Shanghai, Tianjin/Jinan → Beijing), labeled as the anchor city. The return path is measured from the machine itself, not approximated by a stand-in probe.
- **Measurement count and limits**: one city dual-stack = 12 inbound measurements (3 probes × 2 stacks × traceroute+TCP, retries extra); more cities take longer. Globalping's anonymous limit is 250 tests/hour, so repeated multi-city runs can hit it — misses are noted; set `GLOBALPING_TOKEN` to raise it to 500, or wait an hour.

## What traces it leaves

- **On the machine, almost none**: nothing installed, no config/firewall/sysctl changes, no service restarts (deps install only with explicit `--bootstrap`); the temp directory is removed on exit, including interrupts. By default only the `wheredirunoffto-YYYYMMDD-HHMMSS.txt` from `tee` and the `wheredirunoffto-YYYYMMDD-HHMMSS.html` from `--share/--html` remain; output filenames carry a timestamp and never overwrite existing files; add `--no-trace` to delete only the files this run created (including JSON), leaving existing files untouched. The command in shell history is beyond the script's reach (a child process cannot clear its parent shell) — run `history -c; history -w` yourself before `exit`; the SSH login itself is in system logs (auth.log/journal), which need root to touch and should be left alone.
- **On the network, unavoidable parts**: inbound must send the machine's full IP to Globalping (probes need a target) and leaves a measurement record there; hop ASN lookup sends public hop IPs to ip-api.com over plaintext HTTP (your own IP is not sent; `--no-asn` disables it, leaving only the built-in prefix table); `--share` uploads the masked route map to temp.sh for ~3 days, viewable by anyone with the link — omit it to upload nothing. If you don't want Globalping to know the IP, use `--return-only`.
- On the provider side it's just ordinary ping/traceroute traffic.

## Using it on small NAT boxes

- A small NAT box usually has just one shared public entry IP plus a few mapped ports; the machine itself gets a private address, and many are single-stack. When the auto-detected address isn't public, inbound is skipped with an explanation in the summary — that's correct, don't mistake the provider gateway's route for the machine's own; the return path still measures as usual. The minority with a public IPv6 measure normally on that stack.
- For tiny-memory machines, one command handles deps plus a health check: `wget -qO- https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh | sh -s -- --bootstrap --doctor` (`--bootstrap` installs python3 etc. via apk/apt only when explicitly given; by default nothing is installed or reconfigured). On Alpine without curl, fetch via wget: `wget -qO- https://raw.githubusercontent.com/wehadqiuqiu/wheredirunoffto/main/route-test.sh | sh -s -- --doctor` (if wget complains about certificates, `apk add ca-certificates curl` first).
- To measure IPv4 inbound: `--target4` takes the provider's **public entry IP**, `--tcp-port` takes the **mapped external port** (not the internal port, not the default 443). The script auto-detects NAT and switches to TCP traceroute through the mapped port, labeling results "NAT入口" (NAT entry). Example: `./route-test.sh --target4 <provider-entry-IP> --tcp-port <mapped-external-port> --html`.
- If the local address looks public but ports are shared (1:1 mapping style), force NAT handling with `--nat4` / `--nat6` / `--nat`.
- Without a mapped port, don't measure inbound: ICMP only reaches the provider gateway. The return path is unaffected by NAT and measures as usual; if the container lacks ping permission, the script says so explicitly — that's a permission issue, not a route issue.

## Output

- The text ends with a **summary table**: direction / city / carrier / route quality (premium CMIN2, CN2 GIA, 9929 / good CN2 GT / plain 163, 4837, CMI / suspected HE detour) / latency / loss per route — screenshot just that part to share. Quality is judged from the hop ASN sequence, for reference only.
- Inbound runs in parallel; dual-stack takes about 1–2 minutes. TCP latency is the median of 5 packets, with jitter reported.
- Return path adds a large-packet ping set (1472B/1452B) besides the small-packet one; large packets failing or spiking usually means MTU/QoS issues.
- A failed probe retries with the next-nearest same-carrier probes (up to 3); hops are labeled with backbone names (e.g. NTT, HE, CMI), so detours are obvious at a glance.
- Route quality includes the Unicom 10099 tier; insufficient evidence is labeled "unknown" rather than guessed. Hop labels keep backbone names only, no city (geo databases mislabel broadcast segments, faking detours).

If not a single measurement produced data, the script exits with code 3 (handy for scripting/CI); 0 means data was collected.

## Reading the results

- Inbound traceroute totals are **round-trip** values, not one-way; don't add them to return latency.
- Anchors showing 100% ping loss usually means ICMP filtering — look at the last visible mtr hop instead of declaring it down.
- ICMP loss is not TCP loss; anchors and transit routers commonly rate-limit ICMP. Judge real loss by actual TCP traffic.
- Routes vary a lot by time of day; a pretty off-peak result doesn't guarantee peak-hour performance. Run it again at peak and compare.
- Probes are other people's home broadband, so single runs have variance; cities without probes are filled from the nearest city with a note — check `--list-probes` for what's currently available.

## Development

- Offline smoke test: `sh tests/smoke.sh` (stubs ip/ping/mtr, no real measurement).
- Version history in [CHANGELOG.md](CHANGELOG.md); MIT license.

## Tested environments

- Real machines: Debian 13, Ubuntu 24.04 (dual-stack VPS, incl. mawk)
- Simulated: Alpine ash/BusyBox, small NAT boxes (private single-stack), IPv6-only, tiny memory (113MB)
- Not yet on real hardware: IPv6-only machines and specific NAT models; reports welcome
