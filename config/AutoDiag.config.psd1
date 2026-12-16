@{
    # ============================================================
    #  AutoDiag 配置文件  (UTF-8 with BOM)
    #  改完直接生效, 不需要重新注册任务. 路径均支持环境变量
    # ============================================================

    # ---------- 启动 / 调度 ----------
    Startup = @{
        TaskName        = 'AutoDiag-Startup'          # 计划任务名(注册/卸载时用)
        DelayMinutes    = 3                           # 登录后延迟几分钟再开始(等内核+火绒加载完)
        IdleWaitMinutes = 10                          # 若开启"空闲才跑", 最多等多久(分钟)
        HoldoffMinutes  = 30                          # 开机后多久内, 只跑轻量(网络可用性)检测, 不跑重度(磁盘/编译)
        RepeatMinutes   = 0                           # 0 = 开机后闭环跑一次; 想要常驻定时跑就写 360 之类
        MinBattery      = 25                          # 电池低于该百分比且没插电时, 不跑重度检测
        Threads         = 6                           # 各模块并行线程数
        ModuleTimeoutSec= 900                         # 单个模块最长运行时间(秒), 超时强杀算失败
        RunOnBattery    = $true                       # 未插电时是否仍跑(轻量总是跑)
    }

    # ---------- 输出 ----------
    Output = @{
        # 报告输出根目录。留空 '' 则用桌面。
        # 支持环境变量(%VAR% 写法)和 ~ 前缀，例如 '%USERPROFILE%\Documents'
        Root             = 'D:\Users\%USERNAME%\Documents'
        DesktopSubFolder = 'AutoDiag'                 # 根目录下生成的文件夹名
        KeepReports      = 10                         # 保留最近多少份报告, 多的自动清
        KeepLogsDays     = 30
        OpenReportHtml   = $false                     # 跑完后是否自动打开 HTML 报告
        NotifyOnFinish   = $true                      # 跑完弹个气泡/托盘提示
    }

    # ---------- 各模块开关 (整体) ----------
    Modules = @{
        SysReady   = $true    # 0  系统就绪状态/开机事件(内核+火绒与否)
        Hardware   = $true    # 1  传感器/温度/风扇/电池
        Perf       = $true    # 2  CPU/GPU/磁盘/网络 速度基准
        Env        = $true    # 3  开发/游戏/办公 环境胜任度
        Network    = $true    # 4  端口/丢包/海内外节点/网站/hosts
        Software   = $true    # 5  重要软件与进程状态
        Logs       = $true    # 6  系统日志/错误日志/软件日志
        Security   = $true    # 7  安全软件/防护状态/补丁
        WslVirt    = $true    # 8  WSL / 虚拟化(Hyper-V, VBS) / Docker
        Inventory  = $true    # 9  快照对比: 软件/服务/驱动/网络 变化
        SysInternals = $true  # 11 Sysinternals 联动 + 基础信息/运行时/浏览器/数据库/SMART 详表
        Locate     = $true    # 12 全盘软件定位(把装在其他盘的软件也找出来)
        DeepExtra  = $true    # 10 深度补充: 时间同步/电源/还原点/组策略/证书/计划任务/字体/区域/登录历史/ARP/DNS/BCD/COM/关联
        Summary    = $true    # 汇总 + HTML 报告
    }

    # ---------- 关键进程规则 ----------
    # 作用: 判定"系统是否就绪", 缺失/异常写进报告的置顶警告区
    # Expect : Running / Stopped  (想要的状态)
    # Mode   : Strict = 状态不符就算异常 ; Info = 仅记录
    ProcessRules = @(
        @{ Name='System';     Mode='Info';   Expect='Running'; Note='内核' }
        @{ Name='smss';       Mode='Strict'; Expect='Running'; Note='会话管理器' }
        @{ Name='csrss';      Mode='Strict'; Expect='Running'; Note='客户端服务' }
        @{ Name='wininit';    Mode='Strict'; Expect='Running'; Note='初始化' }
        @{ Name='services';   Mode='Strict'; Expect='Running'; Note='服务控制' }
        @{ Name='lsass';      Mode='Strict'; Expect='Running'; Note='安全认证' }
        @{ Name='winlogon';   Mode='Strict'; Expect='Running'; Note='登录' }
        @{ Name='explorer';   Mode='Info';   Expect='Running'; Note='桌面' }
        @{ Name='HipsDaemon'; Mode='Strict'; Expect='Running'; Note='火绒主控' }
        @{ Name='HipsMain';   Mode='Info';   Expect='Running'; Note='火绒主界面' }
        @{ Name='HipsTray';   Mode='Info';   Expect='Running'; Note='火绒托盘' }
        @{ Name='HipsCtrl';   Mode='Info';   Expect='Running'; Note='火绒控制' }
        @{ Name='dwm';        Mode='Info';   Expect='Running'; Note='桌面合成' }
        @{ Name='SearchIndexer'; Mode='Info'; Expect='Running'; Note='搜索索引' }
    )

    # 关键服务 (Strict = 异常要报警)
    ServiceRules = @(
        @{ Name='SysMain';      Mode='Info';   Expect='Running'; Note='内存预读, 影响开机速度' }
        @{ Name='HipsDaemon';   Mode='Strict'; Expect='Running'; Note='火绒' }
        @{ Name='WinDefend';    Mode='Info';   Expect='Running'; Note='Defender' }
        @{ Name='wuauserv';     Mode='Info';   Expect='Running'; Note='Windows 更新' }
        @{ Name='eventlog';     Mode='Strict'; Expect='Running'; Note='事件日志' }
        @{ Name='AudioSrv';     Mode='Info';   Expect='Running'; Note='音频' }
        @{ Name='Dhcp';         Mode='Strict'; Expect='Running'; Note='DHCP 客户端' }
        @{ Name='Dnscache';     Mode='Strict'; Expect='Running'; Note='DNS 缓存' }
        @{ Name='nsi';          Mode='Info';   Expect='Running'; Note='网络存储接口' }
        @{ Name='LanmanWorkstation'; Mode='Strict'; Expect='Running'; Note='SMB 客户端' }
        @{ Name='VMTools';      Mode='Info';   Expect='Running'; Note='虚拟机工具(无则为空)' }
        @{ Name='com.docker.service'; Mode='Info'; Expect='Running'; Note='Docker 引擎' }
        @{ Name='LxssManager';  Mode='Info';   Expect='Running'; Note='WSL' }
        @{ Name='vmcompute';    Mode='Info';   Expect='Running'; Note='Hyper-V 计算' }
    )

    # ---------- 重要软件 (名称推断/命令探测/常见路径) ----------
    # Probe: 可以填命令名, 也可以填绝对路径或带通配符的路径
    SoftwareRules = @(
        @{ Name='VS Code';        Probe=@('code');                                        Mode='Info'; NeedVisiting=$true }
        @{ Name='Visual Studio';  Probe=@('C:\Program Files\Microsoft Visual Studio\*','C:\Program Files (x86)\Microsoft Visual Studio\*'); Mode='Info'; NeedVisiting=$true }
        @{ Name='VirtualBox';     Probe=@('$env:ProgramFiles\Oracle\VirtualBox\VBoxManage.exe','cmd=VBoxManage'); Mode='Info'; NeedVisiting=$true }
        @{ Name='WSL';            Probe=@('$env:SystemRoot\System32\wsl.exe');            Mode='Info' }
        @{ Name='CPU-Z';          Probe=@('$env:ProgramFiles\CPUID\CPU-Z\cpuz.exe','${env:ProgramFiles(x86)}\CPUID\CPU-Z\cpuz.exe','C:\systemtools_windows\*cpuz*'); Mode='Info' }
        @{ Name='DSH (本机)';     Probe=@('dsh');                                         Mode='Info' }
        @{ Name='Qwen CLI';       Probe=@('qwen');                                        Mode='Info' }
        @{ Name='WPS Office';     Probe=@('${env:ProgramFiles(x86)}\Kingsoft\WPS Office\*','$env:ProgramFiles\Kingsoft\WPS Office\*','$env:LOCALAPPDATA\Kingsoft\WPS Office\*'); Mode='Info' }
        @{ Name='Docker Desktop'; Probe=@('docker','$env:LOCALAPPDATA\Programs\DockerDesktop\resources\bin\docker.exe'); Mode='Info' }
        @{ Name='Git';            Probe=@('git');                                         Mode='Info' }
        @{ Name='Notepad++';      Probe=@('$env:ProgramFiles\Notepad++\notepad++.exe','${env:ProgramFiles(x86)}\Notepad++\notepad++.exe'); Mode='Info' }
        @{ Name='PowerShell 7';   Probe=@('$env:ProgramFiles\PowerShell\7\pwsh.exe','pwsh'); Mode='Info' }
        @{ Name='重定向 PS7 入口'; Probe=@('pwsh');            Mode='Info'; Alias='pwsh7' }
        @{ Name='7-Zip';          Probe=@('$env:ProgramFiles\7-Zip\7z.exe');              Mode='Info' }
        @{ Name='Python';         Probe=@('python','py');                                 Mode='Info' }
        @{ Name='Node.js / pnpm'; Probe=@('node','pnpm');                                 Mode='Info' }
        @{ Name='Windows Terminal'; Probe=@('wt');                                        Mode='Info' }
        @{ Name='火绒安全';       Probe=@('$env:ProgramFiles\Huorong\Sysdiag\*','${env:ProgramFiles(x86)}\Huorong\Sysdiag\*','E:\Program Files\Huorong\Sysdiag\*','D:\Program Files\Huorong\Sysdiag\*','$env:ProgramFiles\Sysdiag\*'); Mode='Info' }
    )

    # ---------- 环境胜任度 (轻/中/重) ----------
    # 每一项 = 一条需求, 缺了不算错, 只打分
    # Want: 期望值(数值型比较用), Kind: min(不低于) / present(存在即可)
    Profiles = @(
        @{
            Name='轻环境';    # 聊天/浏览器/办公文档/看视频
            Needs=@(
                @{ Item='内存(GB)';        Kind='min'; Want=4;  Fmt='GB' }
                @{ Item='可用磁盘(GB)';    Kind='min'; Want=10; Fmt='GB' }
                @{ Item='逻辑核心';        Kind='min'; Want=2 }
                @{ Item='网络可达';        Kind='present' }
                @{ Item='字体/输入法可用'; Kind='present' }
            )
        }
        @{
            Name='中环境';    # 开发IDE/轻量编译/容器/多标签浏览器
            Needs=@(
                @{ Item='内存(GB)';        Kind='min'; Want=12; Fmt='GB' }
                @{ Item='可用磁盘(GB)';    Kind='min'; Want=40; Fmt='GB' }
                @{ Item='逻辑核心';        Kind='min'; Want=6 }
                @{ Item='SSD 系统盘';      Kind='present' }
                @{ Item='磁盘顺序读(MB/s)';Kind='min'; Want=200 }
                @{ Item='磁盘随机4K读(MB/s)';Kind='min'; Want=10 }
                @{ Item='Git';             Kind='present' }
                @{ Item='VS Code';         Kind='present' }
                @{ Item='Python';          Kind='present' }
                @{ Item='Node.js / pnpm';  Kind='present' }
            )
        }
        @{
            Name='重环境';    # 大型编译/游戏/虚拟机/多容器
            Needs=@(
                @{ Item='内存(GB)';        Kind='min'; Want=24; Fmt='GB' }
                @{ Item='可用磁盘(GB)';    Kind='min'; Want=80; Fmt='GB' }
                @{ Item='逻辑核心';        Kind='min'; Want=12 }
                @{ Item='GPU 可用驱动';    Kind='present' }
                @{ Item='GPU 独立显存(MB)';Kind='min'; Want=4096 }
                @{ Item='磁盘顺序读(MB/s)';Kind='min'; Want=400 }
                @{ Item='磁盘随机4K读(MB/s)';Kind='min'; Want=20 }
                @{ Item='虚拟化可用(VT-x/AMD-V)'; Kind='present' }
                @{ Item='Docker Desktop';  Kind='present' }
                @{ Item='Visual Studio';   Kind='present' }
            )
        }
        @{
            Name='游戏环境';
            Needs=@(
                @{ Item='内存(GB)';        Kind='min'; Want=16; Fmt='GB' }
                @{ Item='GPU 可用驱动';    Kind='present' }
                @{ Item='GPU 独立显存(MB)';Kind='min'; Want=4096 }
                @{ Item='GPU 驱动版本健康';Kind='present' }
                @{ Item='DirectX 组件';    Kind='present' }
                @{ Item='游戏网络延迟(ms)';Kind='max'; Want=120 }
                @{ Item='丢包率(%)';       Kind='max'; Want=1 }
            )
        }
        @{
            Name='办公环境';
            Needs=@(
                @{ Item='WPS Office';      Kind='present' }
                @{ Item='打印机/打印服务'; Kind='present' }
                @{ Item='字体/输入法可用'; Kind='present' }
                @{ Item='远程桌面可用';    Kind='present' }
                @{ Item='剪贴板/盘符可写'; Kind='present' }
            )
        }
    )

    # ---------- 网络检测 ----------
    Network = @{
        PingCount        = 10          # 丢包率测试包数
        PingTimeoutMs    = 1500
        DnsTestDomains   = @('www.baidu.com','www.qq.com','www.microsoft.com','github.com')
        # 海内外节点: 名称 / 主机 / 期望最大延迟(ms)
        Nodes = @(
            @{ Name='网关';        Host='__GATEWAY__';        MaxMs=5 }
            @{ Name='阿里 DNS';    Host='223.5.5.5';          MaxMs=60 }
            @{ Name='腾讯 DNS';    Host='119.29.29.29';       MaxMs=80 }
            @{ Name='百度';        Host='www.baidu.com';      MaxMs=120 }
            @{ Name='哔哩哔哩';    Host='www.bilibili.com';   MaxMs=150 }
            @{ Name='腾讯云';      Host='cloud.tencent.com';  MaxMs=150 }
            @{ Name='GitHub';      Host='github.com';         MaxMs=400 }
            @{ Name='Cloudflare';  Host='1.1.1.1';            MaxMs=300 }
            @{ Name='Google';      Host='8.8.8.8';            MaxMs=400 }
            @{ Name='微软';        Host='www.microsoft.com';  MaxMs=350 }
            @{ Name='Steam';       Host='store.steampowered.com'; MaxMs=450 }
            @{ Name='NuGet/微软源'; Host='www.nuget.org';     MaxMs=400 }
        )
        # 知名/常用网站 (HTTP 状态码)
        Websites = @(
            'https://www.baidu.com','https://www.bing.com','https://www.qq.com',
            'https://www.zhihu.com','https://www.bilibili.com','https://github.com',
            'https://www.microsoft.com','https://learn.microsoft.com','https://www.nuget.org',
            'https://pypi.org','https://registry.npmmirror.com','https://www.jetbrains.com'
        )
        # 端口服务检查: 本机监听 / 远程连通
        PortChecks = @(
            @{ Kind='local';  Host='127.0.0.1';  Port=135;  Note='RPC' }
            @{ Kind='local';  Host='127.0.0.1';  Port=445;  Note='SMB' }
            @{ Kind='local';  Host='127.0.0.1';  Port=5173; Note='Vite 默认' }
            @{ Kind='local';  Host='127.0.0.1';  Port=8080; Note='常见本地服务' }
            @{ Kind='local';  Host='127.0.0.1';  Port=17453; Note='DSH Web GUI' }
            @{ Kind='local';  Host='127.0.0.1';  Port=3000; Note='Node 默认' }
            @{ Kind='remote'; Host='github.com'; Port=22;   Note='Git SSH' }
            @{ Kind='remote'; Host='github.com'; Port=443;  Note='Git HTTPS' }
            @{ Kind='remote'; Host='tmdb.org';   Port=443;  Note='海外 443' }
        )
        HostsCheck         = $true    # hosts 文件: 大小/修改时间/可疑条目
        TracerouteTo       = '223.5.5.5'
        TracerouteMaxHops  = 12
        SpeedtestEnabled   = $false   # 需要 speedtest.exe (未内置); 打开则尝试用在线测速
        LargeDownloadTest  = $false   # 用大文件下载测吞吐(耗流量, 默认关)
    }

    # ---------- 基准测试 ----------
    Bench = @{
        CpuSingleThreadMs   = 300      # 单线程计算计时时长
        CpuMultiThreadSecs  = 3        # 多线程计时时长
        HashMB              = 128      # SHA256 吞吐 (MB)
        DiskTestSizeMB      = 256      # 磁盘顺序/随机测试文件大小
        DiskTestTargets     = @('C:','D:','F:','I:')   # 只测存在的盘
        DiskSkipIfLowBattery= $true
        GpuBenchEnabled     = $true    # D3D 可用性 + nvidia-smi 静态信息
        GpuShortLoadSec     = 5        # 短暂负载采样时间(看频率/温度爬升)
        NetworkThroughputMB = 0        # 0 = 不测(走 Speedtest 方式的话太慢)
    }

    # ---------- 日志检测 ----------
    LogsConfig = @{
        EventHoursBack   = 24
        TopErrorCount    = 40
        EventLogNames    = @('System','Application','Security','Microsoft-Windows-Kernel-Boot','Microsoft-Windows-Kernel-PnP')
        SoftwareLogDirs  = @(
            '$env:APPDATA\Code\logs',                       # VS Code
            '$env:LOCALAPPDATA\Docker\log',                 # Docker
            '$env:APPDATA\Code\logs\*\window*',             # VS Code 窗口日志
            '$env:ProgramFiles\Huorong\Sysdiag\Log',        # 火绒(若有)
            '$env:LOCALAPPDATA\VirtualBox',                 # VBox
            '$env:USERPROFILE\.dsh\logs',                   # DSH 自身
            '$env:APPDATA\Terminal Server Client\Logs'
        )
        # CBS/DISM/Setup 等关键日志
        ExtraFiles = @(
            '$env:SystemRoot\Logs\CBS\CBS.log',
            '$env:SystemRoot\Logs\DISM\dism.log',
            '$env:SystemRoot\Panther\setupact.log',
            '$env:SystemRoot\Minidump',
            '$env:SystemRoot\MEMORY.DMP'
        )
        MaxTailLines     = 2000        # 每个日志抓最后多少行做关键字统计
        StopOnChannelError = $false
    }

    # ---------- 安全 / 防护 ----------
    SecurityConfig = @{
        CheckDefender  = $true
        CheckTpm       = $true
        CheckSecureBoot= $true
        CheckBitLocker = $true
        CheckFirewall  = $true
        CheckUpdates   = $true
        UpdateMaxDays  = 35            # 距上次更新超过天数 -> 提醒
    }

    # ---------- 快照对比 ----------
    InventoryConfig = @{
        CompareFields = @('Software','Services','Drivers','Startup','HostsHash')
        WarnOnRemove  = @('Software','Startup','Services')
    }

    # ---------- 外置工具 ----------
    Tools = @{
        NSudoLC    = 'C:\systemtools_windows\NSudo_8.2_All_Components\NSudo Launcher\x64\NSudoLC.exe'
        Sysinternals = 'C:\systemtools_windows\SysinternalsSuite'
    }

    # ---------- 提权 ----------
    # 计划任务本身带 HighestAvailable, 一般不缺权限; 若某些模块明确 30x 失败, 保持 $false 以免弹 UAC
    UseNSudoForModule = $false
}
