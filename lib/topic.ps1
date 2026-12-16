# ============================================================
#  模块标题映射
# ============================================================

function Get-ADModuleTitle {
    param([string]$Name)
    $map = @{
        SysReady  = '① 系统就绪 / 开机链路 / 自启动'
        Hardware  = '② 硬件状态 · 传感器与基础指标'
        Perf      = '③ 硬件速度基准 · CPU / 内存 / 磁盘 / GPU'
        Env       = '④ 环境胜任度 · 开发 / 游戏 / 办公'
        Network   = '⑤ 网络环境 · 连通 / 端口 / 节点 / hosts'
        Software  = '⑥ 软件与进程状态'
        Logs      = '⑦ 系统日志 / 错误日志 / 软件日志'
        Security  = '⑧ 安全与系统完整性'
        WslVirt   = '⑨ WSL / 虚拟化 / 容器'
        Inventory = '⑩ 快照对比 · 系统变化'
        DeepExtra = '⑩· 深度补充 · 时间/电源/策略/证书/任务/字体/登录'
        SysInternals = '⑪ Sysinternals 联动 · 基础信息 · 签名 · 数据流'
        Locate = '⑫ 全盘软件定位 · 装在其他盘的软件'
        Summary   = '⑪ 汇总评分与建议'
    }
    if ($map.ContainsKey($Name)) { return $map[$Name] }
    return $Name
}
