# ChatGPT / Codex v2rayN Launcher

Windows 桌面客户端的代理启动器，当前版本 **2.7.0**。支持 Microsoft Store 安装的 `OpenAI.Codex`，并兼容部分旧版 ChatGPT 安装。

## 功能

- 桌面快捷方式静默启动，不显示命令行窗口。
- 向客户端传入 Chromium 代理参数，默认使用 `http://127.0.0.1:10808`。
- 客户端已带正确代理参数运行时，恢复并前置现有窗口。
- 设置当前用户登录 Windows 后通过脚本启动，并禁用原客户端的打包应用自启动项。
- 登录启动时先等待代理端口和 OpenAI API 经代理连通，再启动客户端；默认持续等待。
- 保留启动日志、升级备份和原生自启动状态恢复入口。

## 使用

1. 下载仓库 ZIP 并完整解压，或使用 Git 克隆。
2. 启动 v2rayN，确认 HTTP/Mixed 端口为 `127.0.0.1:10808`。
3. 双击 `Create-Desktop-Shortcut.bat`。
4. 使用桌面的 **ChatGPT (v2rayN)** 快捷方式启动客户端。

安装器会将脚本复制到 `%LOCALAPPDATA%\ChatGPT-v2rayN-Launcher`，创建桌面及当前用户的登录启动快捷方式，并修改当前用户的原客户端自启动状态。原状态保存在安装目录的 `Autostart.backup.json`。

若已有未带代理参数的客户端进程，启动器会提示你保存工作并从托盘完全退出，然后等待重新启动；不会自动结束客户端进程。

更新仓库中的脚本后，重新运行安装器，才能同步桌面快捷方式实际使用的副本。已有代理配置会保留。

## 配置

编辑实际使用目录中的 `Launcher.config.json`：

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `ProxyHost` | `127.0.0.1` | 本地代理地址 |
| `ProxyPort` | `10808` | HTTP/Mixed 端口 |
| `ProxyScheme` | `http` | 支持 `http` 或 `socks5` |
| `ConnectTimeoutMs` | `2000` | 端口检测超时，毫秒 |
| `ExitWaitSeconds` | `300` | 等待客户端完全退出，秒 |
| `StartupWaitSeconds` | `0` | 登录时等待代理和网络就绪，`0` 为持续等待；也可设置 10 至 3600 秒 |
| `LaunchVerifySeconds` | `30` | 启动后等待进程与代理参数，秒，范围 10 至 300 |

2.6.0 已检查 `OpenAI.Codex` 26.1021.3705.0 的安装入口和运行中的代理参数；更新期间若已有正确代理的新版进程启动，会直接复用该进程。

2.7.0 在登录时持续等待代理端口和 OpenAI API 检查通过；旧客户端退出后还会重新检查代理。检查仅证明检测请求能通过配置的代理到达 API，并不验证客户端所有流量。

## 诊断与测试

在脚本目录执行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Launcher.ps1 -CheckOnly
```

退出码 `0` 表示检查通过，`1` 表示配置或连接等错误，`2` 表示当前客户端需要退出并重新启动。正常启动日志保存在安装目录的 `logs` 文件夹。

执行隔离分支测试与 Windows 桌面集成探测：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Test-Launcher.ps1
```

测试需要 Windows、Windows PowerShell 5.1 和可用的 Windows Script Host。桌面集成测试应在正常用户会话中运行。

## 恢复与卸载

在实际安装目录运行以下命令，移除脚本登录启动项并恢复首次安装前保存的原生自启动状态：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Configure-Autostart.ps1 -Restore
```

随后可删除桌面快捷方式和 `%LOCALAPPDATA%\ChatGPT-v2rayN-Launcher`。

## 已知限制

- 不修改 Windows 系统代理或 v2rayN 配置，不启用 TUN。
- Chromium 代理参数不保证覆盖原生后台组件或外部登录浏览器的全部流量。
- 客户端更新后若绕过脚本自行重启，可能丢失代理参数，需要完全退出并通过快捷方式重新启动。
- 客户端包名、入口、网络实现或自启动行为变化，可能需要调整脚本。
- 脚本检测到代理参数存在，不等于已验证所有请求都经过代理。

更多使用说明见 [README.txt](README.txt)。
