# AutoDiag · 开机即体检的 Windows 系统诊断专家
*拿来当嘉豪也不是不行*

> 每次开机自动跑一遍 11 大模块、60+ 维度的全身体检,三份报告 + 一个实时指挥大屏。
> 纯 PowerShell 5.1 实现,**零第三方依赖、离线运行、绿色无残留**。
> 不装驱动、不改注册表、不驻留后台——你的电脑,自己会说话了。

---

## 它到底能干什么

**一句话**:Windows 开机后自动体检(硬件 / 性能 / 网络 / 环境 / 软件 / 日志 / 安全 / 虚拟化),把问题摆到你面前,而不是等你卡了、蓝了、游戏掉帧了才想起来查。

### 🩺 开机自动体检,不抢启动不卡机

- 通过计划任务开机自启,默认**延迟 3 分钟**,等内核和杀毒软件就绪后才开始干活;
- 开机 30 分钟内自动降级为轻量模式(只查状态,不压磁盘);
- 电池电量低且没插电时,自动跳过磁盘测速这类重负载;
- 关键进程逐条核对(内核 / 会话 / 火绒 / Defender……),谁该跑没跑,报告置顶告警。

### 📊 三份报告,总有一份合你口味

| 格式 | 用途 |
|---|---|
| `AutoDiag_<时间>.html` | **推荐看这个**:深色主题,顶部警告区 + 评分仪表 + 目录跳转 + 彩色表格 |
| `AutoDiag_<时间>.txt` | 纯文本 UTF-8,记事本直接看,出问题直接贴给别人 |
| `AutoDiag_<时间>.json` | 结构化数据,自己写脚本再分析 |

每次跑完自动打开(可关),`Documents\AutoDiag\最新报告.html` 永远指向最近一次;
旧报告自动清理,只留最近 10 份。

### 🖥️ 指挥中心式管理大屏(实时监控)

双击 `AutoDiag-Dashboard.bat` → 浏览器打开 `http://127.0.0.1:8787/cc.html`:

- CPU / 内存 / 磁盘 / 网络实时曲线 + 环形仪表,60+ 指标,**53–150 ms/次** 采样,CPU 占用可忽略;
- 任务管理器看不到的深度数据:内核对象、页文件峰值、逐盘延迟与队列、句柄泄漏趋势、TCP 状态分布、网卡错误包;
- 9 个页面(指挥中心 / 处理器 / 内存 / 存储 / 网络 / 图形 / 进程 / 日志 / 报告),ALERT 跑马灯循环滚动告警;
- 纯原生 HTML/CSS/JS(Canvas 手绘图表),零 CDN,**断网照样用**。

### 🔍 会主动告警,还告诉你为什么

多核加速比明显低于核心数(功耗墙/降频)、PATH 重复项与超长、丢包与延迟超标、
端口全网卡暴露、蓝屏与崩溃统计、WER 堆积、可疑自启动项、驱动缺失设备、服务异常增减……
每条警告按影响从大到小排序,并附原因与处理方向。

### 🧩 智能但不折腾

- 磁盘测速的 256 MB 临时文件用完即删;
- 卸载 = 删一个计划任务 + 删一个文件夹,**不写注册表、不留服务、无残留**;
- 非管理员也能跑,只是个别项(事件日志 / SMART / BitLocker)显示"受限"。

---

## 快速开始(三步)

1. **右键** `AutoDiag-Task.bat` → **以管理员身份运行** → 选 `1` 安装开机自动检测
2. **重启电脑**,等 3 分钟,打开 `Documents\AutoDiag\最新报告.html`
3. 想立刻看效果:双击 `AutoDiag-Run.bat` → 选 `2`(轻量模式,约 1 分钟)

> 管理大屏:双击 `AutoDiag-Dashboard.bat` → 选 `1`,浏览器自动打开。
> ⚠️ 大屏默认只监听本机(`127.0.0.1`);选 `3` 可开局域网访问,但会把系统信息暴露给局域网,**只在可信网络里用**。

---

## 11 个检测模块,一次跑完

| # | 模块 | 查什么 |
|---|------|--------|
| 0 | SysReady | 开机就绪链路 / 关键进程 / 自启动项与可疑项 |
| 1 | Hardware | 传感器 / 温度 / 风扇 / 电池损耗 / 内存条逐槽 / SMART / 设备异常 |
| 2 | Perf | CPU 单/多核与加速比、内存带宽、SHA256、磁盘顺序 + 随机 4K、环回吞吐 |
| 3 | Env | 开发 / 游戏 / 办公环境胜任度逐项打分 |
| 4 | Network | 丢包 / 延迟 / 12 个海内外节点 / 网站状态 / 端口暴露面 / hosts |
| 5 | Software | 重要软件进程 / 服务健康 / TOP 占用 / 已装程序 / 冲突检测 |
| 6 | Logs | 事件日志统计 / 蓝屏 / 应用崩溃 / 软件日志 / CBS / WER |
| 7 | Security | Defender / 第三方 AV / 防火墙 / HVCI / TPM / BitLocker / 补丁 |
| 8 | WslVirt | WSL / Hyper-V / VirtualBox / Docker / 虚拟化开关 |
| 9 | Inventory | 与上次快照对比:软件 / 服务 / 驱动 / 自启动 增删变化 |
| 10 | DeepExtra | 时间同步 / 电源 / 还原点 / 组策略 / 证书 / 计划任务 / 字体 / ARP / DNS / BCD |
| 11 | SysInternals | Sysinternals 联动 + 基础信息 / 运行时 / 浏览器 / 数据库 / SMART 详表 |
| 12 | Locate | 全盘软件定位(装在别的盘的软件也不漏) |

最后 `Summary` 汇总:6 维评分(CPU 单核 / 多核、内存、磁盘、网络、存储余量、散热)+ 环境胜任度结论 + 警告汇总 + 自动优化建议。各模块可并行跑,也可单独跑(见下)。

---

## 目录结构

```
AutoDiag\
├─ AutoDiag.ps1                 主控:加载配置 / 调度模块 / 生成报告
├─ AutoDiag.vbs                 静默启动器(计划任务指向它,无黑框)
├─ AutoDiag-Run.bat             手动一键运行(全量 / 轻量)
├─ AutoDiag-Task.bat            安装 / 卸载 / 查看 / 测试 开机任务
├─ AutoDiag-Dashboard.bat       管理大屏启动器(含启停菜单)
├─ AutoDiag-Dashboard.vbs       大屏静默启动
├─ web\                         管理大屏前端(9 页 + 公共资源)
├─ src\dashboard_server.ps1     大屏 HTTP 服务 + 采集循环
├─ src\                         13 个检测模块 + 汇总,可单独跑
├─ config\AutoDiag.config.psd1  全部可调项(进程规则 / 节点 / 网站 / 阈值 / 评分)
├─ lib\                         共享库(路径 / 并行 / 渲染 / 报告 / 任务)
├─ state\  logs\  temp\         运行数据(不入库)
```

---

## 常用自定义

全部在 `config\AutoDiag.config.psd1`,改完立即生效,**不用重新注册任务**:

```powershell
# 关掉磁盘测速(保护 SSD / 省时间)
Modules = @{ Perf = $false }

# 只测 C 盘
Bench = @{ DiskTestTargets = @('C:') }

# 把某个进程从"必须运行"降级为"仅记录"
ProcessRules = @( @{ Name='HipsMain'; Mode='Info'; Expect='Running'; Note='火绒主界面' } )

# 加一个你要监控的网站 / 节点
Network = @{ Websites = @('https://你的站.com') }
Network = @{ Nodes = @( @{ Name='自建'; Host='你的IP'; MaxMs=100 } ) }

# 报告保留 30 份
Output = @{ KeepReports = 30 }

# 报告输出目录(支持环境变量与 ~ 前缀,留空用桌面)
Output = @{ Root = '%USERPROFILE%\Documents' }
```

---

## 单独跑某个模块(调试用)

```powershell
# 全量
powershell -NoProfile -ExecutionPolicy Bypass -File .\AutoDiag.ps1 -Mode full -NoTask

# 只看网络
powershell -NoProfile -ExecutionPolicy Bypass -File .\AutoDiag.ps1 -Mode full -Module Network -NoTask

# 轻量(不压磁盘)
powershell -NoProfile -ExecutionPolicy Bypass -File .\AutoDiag.ps1 -Mode light -NoTask
```

模块名:`SysReady` `Hardware` `Perf` `Env` `Network` `Software` `Logs` `Security` `WslVirt` `Inventory` `Summary`

---

## 权限说明

- **建议管理员运行**:注册计划任务、读 SMART / 电池损耗 / BitLocker / 部分事件日志需要提权;
- 非管理员也能跑,个别项显示"受限",不影响主结论;
- 默认用系统自带 **PowerShell 5.1**(最稳,不怕 PS7 被卸),装 PS7 的机器同样兼容。

## 卸载

右键 `AutoDiag-Task.bat` → 管理员运行 → 选 `2`;再删掉 `AutoDiag\` 程序文件夹和 `Documents\AutoDiag\` 报告文件夹即可,干净无残留。

---

## 系统要求

- Windows 10 / 11(x64)
- PowerShell 5.1(系统自带)
- 零第三方依赖、零联网需求(网络检测只是"检测",不是"依赖")

## License

[MIT](LICENSE) © 2026 silentlatitude
