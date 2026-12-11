Codex / ChatGPT Windows + v2rayN 启动器 2.9.0
==================================================

使用方法
--------
1. 保持 v2rayN 正常运行，确认 HTTP/Mixed 端口为 127.0.0.1:10808。
2. 双击 Create-Desktop-Shortcut.bat，安装或更新桌面快捷方式。
3. 双击桌面“ChatGPT (v2rayN)”，正常启动不显示命令行窗口。
4. 已带正确代理参数运行的客户端会恢复并前置窗口，包括最小化或隐藏到托盘时。
   重复点击不需要等待 API 网络探测；客户端已有窗口时不会再创建一份进程。
5. 如果客户端未带代理参数，交互启动会弹出退出提示，然后在后台等待完全退出后重启。
   保存工作后，从系统托盘选择完全退出；仅关闭窗口可能不够。

Windows 登录自启动
-----------------
安装器会在当前用户的“启动”文件夹创建 ChatGPT (v2rayN).lnk，调用静默启动脚本，
同时禁用 OpenAI.Codex / ChatGPT 安装包的原生 StartupTask。v2rayN 原有自启动保持不变。
登录后脚本持续等待本地代理和 OpenAI API 经代理连通，再启动带代理参数的客户端。
登录时若已有正确代理进程，直接退出，不抢占当前窗口焦点。启动失败仅记录日志。
不要在客户端设置或 Windows 启动应用中重新开启原生 ChatGPT 启动项，避免重复启动。

恢复原生自启动：在安装目录运行
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Configure-Autostart.ps1 -Restore
这会移除脚本自启动快捷方式，并恢复首次安装前保存的原生启动状态。

本次修复
--------
2.5.0 桌面与登录入口使用 wscript.exe -> Launch-Hidden.vbs -> 隐藏 PowerShell，
不经过批处理窗口。正常启动和前置窗口不弹提示；交互启动失败使用消息框并保留日志。
窗口激活结合打包应用激活与 Windows 窗口 API，恢复最小化窗口并尝试设置前台窗口。
诊断用 ChatGPT-v2rayN.bat 和安装器本身仍保留命令行输出。

2.6.0 已检查客户端 26.1021.3705.0 的入口和运行中的代理参数。更新期间如果
已有带代理的新版客户端启动，启动器会复用它。启动验证默认等待 30 秒，并记录
包版本、已有进程路径和代理参数状态，便于诊断客户端更新后的问题。
2.7.0 登录时持续等待代理连通；旧客户端退出后再次检查代理可用性，再启动客户端。

实际安装位置
------------
桌面快捷方式调用的是：
  %SystemRoot%\System32\wscript.exe -> %LOCALAPPDATA%\ChatGPT-v2rayN-Launcher\Launch-Hidden.vbs

仅编辑解压目录或工作区中的脚本，不会更新桌面快捷方式调用的副本。
每次更新脚本后请运行 Create-Desktop-Shortcut.bat。升级备份位于安装目录的 backups。
安装目录中也保留安装器，允许重新生成快捷方式。
不安装快捷方式时，可直接双击当前目录中的 ChatGPT-v2rayN.bat。

自定义代理
----------
编辑实际使用目录中的 Launcher.config.json：
  ProxyHost        代理地址，默认 127.0.0.1
  ProxyPort        HTTP/Mixed 端口，默认 10808
  ProxyScheme      Mixed/HTTP 用 http；纯 SOCKS 端口用 socks5
  ConnectTimeoutMs 端口检测超时，默认 2000 毫秒
  ExitWaitSeconds  等待客户端完全退出，默认 0 表示持续等待；也可设 10 至 3600 秒
  StartupWaitSeconds 登录时等待代理及网络就绪，默认 0 表示持续等待；也可设 10 至 3600 秒
  LaunchVerifySeconds 启动后等待进程和代理参数，默认 30 秒，范围 10 至 300
  InteractiveWaitSeconds 手动启动时等待代理切换恢复，默认 30 秒；0 表示不重试
  ProxyReadyChecks 启动前连续成功的代理检测次数，默认 2，范围 1 至 5

重新安装会保留已有配置值。若需立即报告正在运行的无代理进程而不等待，运行：
  ChatGPT-v2rayN.bat -NoWait
原有 -WaitForExit 参数仍兼容；等待现在也是默认行为。

诊断
----
在实际使用的目录中运行：
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Launcher.ps1 -CheckOnly

检查代理端口、通过指定代理访问 OpenAI API、当前安装包及主进程代理参数。
HTTP 401 表示未携带凭据的请求成功到达 OpenAI，不是登录失败。
退出码 0 表示检查通过；1 表示启动或配置/连接失败；2 表示客户端需要完全退出重启。
-CheckOnly 不会启动、关闭客户端，也不会创建日志。
正常启动的日志位于实际使用目录的 logs\Launcher-时间-进程号.log。
静默入口失败时使用消息框提示；登录自启动失败只写日志。

客户端更新后
------------
启动器每次读取 Microsoft Store 安装信息和 Appx 清单，无需手改版本路径。
同时识别旧版本仍在运行的主进程；等待退出后重新读取安装位置。
OpenAI.Codex 当前安装的桌面入口为 app\ChatGPT.exe；后台 codex.exe 不是桌面入口。
打包应用通过 Windows 激活接口启动，保留程序包身份并传入 Chromium 参数。
启动后检查当前版本主进程是否确实保留 --proxy-server 参数。

代理范围与限制
--------------
启动器不修改 Windows 系统代理或 v2rayN 配置，不启用 TUN，不安装服务，也不自动
结束客户端进程。它向桌面客户端传入 --proxy-server、--proxy-bypass-list 和
--disable-quic，并在启动器进程中设置 HTTP_PROXY / HTTPS_PROXY / ALL_PROXY。
Windows 打包应用激活并不保证继承启动器环境变量，因此不能据此保证原生后台
codex.exe 或所有子进程流量都经代理。检测到 Chromium 参数也不等于验证全部流量。
登录时交给外部浏览器的页面不继承桌面客户端代理参数；该浏览器需要自身可用的代理。
若 API 检测通过但客户端登录、加载或发送仍失败，请结合启动日志进一步排查。

常见问题
--------
- 无法连接代理：检查 v2rayN 和配置中的 HTTP/Mixed 端口。
- Unsupported region：更换 v2rayN 出口节点后重试。
- 等待超时：从系统托盘完全退出客户端，再次双击快捷方式。
- 提示另一个启动器已打开：切换到原启动器窗口完成退出和重启。
- 找不到客户端：在 Microsoft Store 安装或更新 Codex/ChatGPT。
- 图标异常：重新运行安装器；它优先缓存安装包内官方多分辨率图标。

卸载
----
先运行 Configure-Autostart.ps1 -Restore，再删除桌面“ChatGPT (v2rayN)”快捷方式及
  %LOCALAPPDATA%\ChatGPT-v2rayN-Launcher

古怪加速器兼容（2.8.0）
------------------------
激活已有窗口时同样携带代理参数，防止更新期间意外无代理启动。窗口前置被系统
限制时只提示，不再误报整个启动失败。等待旧客户端退出不再默认 5 分钟超时。
代理切换时重试并检测稳定性；忽略 curl 配置和旁路，SOCKS 检测由代理解析 DNS。
日志记录古怪加速器状态及 10808 端口占用。安装器生成 Accelerator-exclusions.local.txt，
列出当前客户端、后台 codex 和代理进程路径，供加速器支持的排除功能使用（如有）。
启动器不会修改加速器私有设置，也不能保证绕过驱动层拦截或上游路由阻断。

图标自动修复（2.9.0）
--------------------
每次桌面或登录启动时，自动检查已有快捷方式的图标。客户端更新后，缓存新版官方
图标到启动器目录，并刷新桌面；缓存丢失或损坏也会自动修复。图标正常时不重复写入。
只修复图标，不修改启动目标和参数；修复失败不影响代理启动。-CheckOnly 不修改图标。
