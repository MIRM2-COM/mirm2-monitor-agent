# MIRM2.COM 云主机资源监控插件

MIRM2.COM 平台云主机资源监控组件与一键安装脚本。仓库只保存 MIRM2.COM 公共程序，不保存任何用户或主机绑定信息。

## 文件说明

- `agent.sh`：MIRM2.COM Linux 资源监控组件，读取 `/proc` 与 `df` 采集 CPU、内存、负载、磁盘读写/使用率、网络收发、uptime，并按 5 秒周期向 MIRM2.COM 平台上报。
- `install.sh`：MIRM2.COM 一键安装脚本，由云主机控制面板动态生成的命令调用；通过短期安装票据绑定到指定主机实例，写入配置并注册系统服务（无 systemd 时回退后台运行）。

## 安装流程

1. 用户在 MIRM2.COM 商城中心进入云主机控制面板，展开“资源监控”。
2. 系统检测到当前主机未安装插件时，展示下载按钮和一键部署命令。
3. 用户复制命令到目标主机以 root 执行；安装脚本先显示 MIRM2.COM 字符横幅与安装提示，按任意键后继续（无交互终端时自动跳过）。
4. 安装脚本向 MIRM2.COM 平台校验安装票据，换取该主机专属凭证，自动绑定当前实例并启动服务。
5. 控制面板按当前 MIRM2.COM 主机实例读取数据；同一用户的多台主机各自使用独立实例记录和凭证。

## 安装后路径

- 程序目录：`/opt/mirm2-monitor-agent/agent.sh`
- 配置文件：`/etc/mirm2-monitor-agent.conf`（权限 600，含实例编号与专属凭证）
- 服务名称：`mirm2-monitor-agent.service`（systemd 不可用时进程 PID 写入 `/run/mirm2-monitor-agent.pid`）
- 日志：systemd 使用 `journalctl -u mirm2-monitor-agent -f`；回退模式使用 `/var/log/mirm2-monitor-agent.log`

## 卸载

```sh
systemctl disable --now mirm2-monitor-agent 2>/dev/null || true
rm -f /etc/systemd/system/mirm2-monitor-agent.service
systemctl daemon-reload 2>/dev/null || true
rm -f /etc/mirm2-monitor-agent.conf /opt/mirm2-monitor-agent/agent.sh /run/mirm2-monitor-agent.pid
```

## 安全说明

- 安装命令中的票据默认 15 分钟有效，仅绑定对应 MIRM2.COM 主机实例，重复部署会轮换该实例专属凭证。
- 仓库与页面中不保存 MIRM2.COM 平台地址、票据或凭证；配置由安装脚本在目标主机本地生成。
- 资源监控组件只向 MIRM2.COM 平台上报指标数据，不上传主机业务数据。
