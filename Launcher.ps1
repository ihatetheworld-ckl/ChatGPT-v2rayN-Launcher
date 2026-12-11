param(
    [switch]$CheckOnly,
    [switch]$WaitForExit = $true,
    [switch]$NoWait,
    [switch]$Quiet,
    [switch]$Startup
)

$ErrorActionPreference = 'Stop'
$launcherVersion = '2.9.0'

. (Join-Path $PSScriptRoot 'Shortcut-Icon.ps1')

trap {
    Stop-WithMessage "Launcher failed: $($_.Exception.Message)"
}

$defaultConfig = [ordered]@{
    ProxyHost        = '127.0.0.1'
    ProxyPort        = 10808
    ProxyScheme      = 'http'
    ConnectTimeoutMs = 2000
    ExitWaitSeconds  = 0
    StartupWaitSeconds = 0
    LaunchVerifySeconds = 30
    InteractiveWaitSeconds = 30
    ProxyReadyChecks = 2
}

function Stop-WithMessage([string]$Message) {
    Write-Host $Message -ForegroundColor Red
    if ($Quiet -and -not $Startup -and -not $CheckOnly) {
        $popup = New-Object -ComObject WScript.Shell
        $null = $popup.Popup(($Message + "`n`nLogs: " + (Join-Path $PSScriptRoot 'logs')), 0, 'Codex / ChatGPT proxy launcher', 16)
    }
    exit 1
}

function Get-LauncherConfig {
    $config = [ordered]@{}
    foreach ($entry in $defaultConfig.GetEnumerator()) {
        $config[$entry.Key] = $entry.Value
    }
    $configPath = Join-Path $PSScriptRoot 'Launcher.config.json'

    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $custom = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
            foreach ($name in $defaultConfig.Keys) {
                if ($null -ne $custom.$name) {
                    $config[$name] = $custom.$name
                }
            }
        } catch {
            Stop-WithMessage "Invalid configuration file '$configPath': $($_.Exception.Message)"
        }
    }

    $config.ProxyHost = [string]$config.ProxyHost
    $config.ProxyScheme = ([string]$config.ProxyScheme).ToLowerInvariant()

    if ([string]::IsNullOrWhiteSpace($config.ProxyHost)) {
        Stop-WithMessage 'ProxyHost cannot be empty.'
    }

    try {
        $config.ProxyPort = [int]$config.ProxyPort
        $config.ConnectTimeoutMs = [int]$config.ConnectTimeoutMs
        $config.ExitWaitSeconds = [int]$config.ExitWaitSeconds
        $config.StartupWaitSeconds = [int]$config.StartupWaitSeconds
        $config.LaunchVerifySeconds = [int]$config.LaunchVerifySeconds
        $config.InteractiveWaitSeconds = [int]$config.InteractiveWaitSeconds
        $config.ProxyReadyChecks = [int]$config.ProxyReadyChecks
    } catch {
        Stop-WithMessage 'ProxyPort and timeout settings must be integers.'
    }

    if ($config.ProxyPort -lt 1 -or $config.ProxyPort -gt 65535) {
        Stop-WithMessage 'ProxyPort must be between 1 and 65535.'
    }
    if ($config.ConnectTimeoutMs -lt 250 -or $config.ConnectTimeoutMs -gt 30000) {
        Stop-WithMessage 'ConnectTimeoutMs must be between 250 and 30000.'
    }
    if ($config.ExitWaitSeconds -ne 0 -and ($config.ExitWaitSeconds -lt 10 -or $config.ExitWaitSeconds -gt 3600)) {
        Stop-WithMessage 'ExitWaitSeconds must be 0 (unlimited) or between 10 and 3600.'
    }
    if ($config.StartupWaitSeconds -ne 0 -and ($config.StartupWaitSeconds -lt 10 -or $config.StartupWaitSeconds -gt 3600)) {
        Stop-WithMessage 'StartupWaitSeconds must be 0 (unlimited) or between 10 and 3600.'
    }
    if ($config.LaunchVerifySeconds -lt 10 -or $config.LaunchVerifySeconds -gt 300) {
        Stop-WithMessage 'LaunchVerifySeconds must be between 10 and 300.'
    }
    if ($config.InteractiveWaitSeconds -lt 0 -or $config.InteractiveWaitSeconds -gt 300) {
        Stop-WithMessage 'InteractiveWaitSeconds must be between 0 and 300.'
    }
    if ($config.ProxyReadyChecks -lt 1 -or $config.ProxyReadyChecks -gt 5) {
        Stop-WithMessage 'ProxyReadyChecks must be between 1 and 5.'
    }
    if ($config.ProxyScheme -notin @('http', 'socks5')) {
        Stop-WithMessage "ProxyScheme must be 'http' or 'socks5'."
    }

    return $config
}

function Test-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutMs) {
    $client = New-Object System.Net.Sockets.TcpClient
    $waitHandle = $null
    try {
        $connect = $client.BeginConnect($HostName, $Port, $null, $null)
        $waitHandle = $connect.AsyncWaitHandle
        if (-not $waitHandle.WaitOne($TimeoutMs, $false)) {
            return $false
        }
        $client.EndConnect($connect)
        return $true
    } catch {
        return $false
    } finally {
        if ($waitHandle) {
            $waitHandle.Close()
        }
        $client.Close()
    }
}

function Test-OpenAiApiViaProxy([string]$ProxyUrl, [int]$TimeoutMs) {
    try {
        $curl = Get-Command curl.exe -ErrorAction Stop
        $timeoutSeconds = [Math]::Max([Math]::Ceiling(($TimeoutMs * 3) / 1000), 5)
        # Ignore .curlrc, inherited bypass rules and local SOCKS DNS resolution.
        # --disable must be the first curl argument to suppress its config file.
        $probeProxy = $ProxyUrl -replace '^socks5://', 'socks5h://'
        $output = & $curl.Source --disable -sS --http1.1 --connect-timeout ([Math]::Max(1, [Math]::Ceiling($TimeoutMs / 1000))) --max-time $timeoutSeconds --proxy $probeProxy --noproxy 'proxy-probe.invalid' -w "`n__STATUS__%{http_code}" https://api.openai.com/v1/models 2>&1
        if ($LASTEXITCODE -ne 0) {
            return [pscustomobject]@{ Passed = $false; Status = 'Connection failed'; Detail = (($output | Out-String).Trim()) }
        }

        $statusLine = $output | Where-Object { $_ -like '__STATUS__*' } | Select-Object -Last 1
        $body = ($output | Where-Object { $_ -notlike '__STATUS__*' }) -join "`n"
        $status = [int]($statusLine -replace '^__STATUS__', '')

        if ($status -eq 401) {
            return [pscustomobject]@{ Passed = $true; Status = 'HTTP 401'; Detail = 'OpenAI is reachable through the proxy (authentication is intentionally omitted).' }
        }
        if ($status -eq 403 -and $body -match '(?i)unsupported[_ ]country|unsupported[_ ]region') {
            return [pscustomobject]@{ Passed = $false; Status = 'Unsupported region'; Detail = 'The proxy exit is rejected by OpenAI. Switch to another v2rayN node.' }
        }
        if ($status -ge 200 -and $status -lt 300) {
            return [pscustomobject]@{ Passed = $true; Status = "HTTP $status"; Detail = 'OpenAI responded through the proxy.' }
        }
        return [pscustomobject]@{ Passed = $false; Status = "HTTP $status"; Detail = 'The OpenAI endpoint did not return a usable response through the proxy.' }
    } catch {
        return [pscustomobject]@{ Passed = $false; Status = 'Connection failed'; Detail = $_.Exception.Message }
    }
}

function Wait-ProxyReady($Config, [string]$ProxyUrl, [bool]$WaitForStartup, [switch]$SingleCheck) {
    $deadline = $null
    if (-not $WaitForStartup) {
        $deadline = [DateTime]::UtcNow.AddSeconds($Config.InteractiveWaitSeconds)
    } elseif ($Config.StartupWaitSeconds -gt 0) {
        $deadline = [DateTime]::UtcNow.AddSeconds($Config.StartupWaitSeconds)
    }
    if ($SingleCheck) { $deadline = [DateTime]::UtcNow }
    $requiredChecks = if ($SingleCheck) { 1 } else { $Config.ProxyReadyChecks }
    $successes = 0
    $lastStatus = $null
    do {
        $portReady = Test-TcpPort -HostName $Config.ProxyHost -Port $Config.ProxyPort -TimeoutMs $Config.ConnectTimeoutMs
        if ($portReady) {
            $check = Test-OpenAiApiViaProxy -ProxyUrl $ProxyUrl -TimeoutMs $Config.ConnectTimeoutMs
            if ($check.Passed) {
                $successes++
                if ($successes -ge $requiredChecks) {
                    Write-Host "Proxy ready: $ProxyUrl ($($check.Status)); $successes successful check(s)."
                    return $check
                }
                $status = "Confirming proxy stability ($successes/$requiredChecks)."
            } else {
                $successes = 0
                $status = "Proxy check failed ($($check.Status)): $($check.Detail)"
            }
        } else {
            $successes = 0
            $status = "Cannot connect to $($Config.ProxyHost):$($Config.ProxyPort). Start v2rayN and check Launcher.config.json plus its HTTP/Mixed port."
        }
        if ($status -ne $lastStatus) {
            Write-Host $status
            if ($WaitForStartup) { Write-Host 'Waiting for the proxy to become usable before starting ChatGPT.' }
            $lastStatus = $status
        }
        if ($null -ne $deadline -and [DateTime]::UtcNow -ge $deadline) {
            return [pscustomobject]@{ Passed = $false; Status = 'Not ready'; Detail = $status }
        }
        Start-Sleep -Seconds 2
    } while ($true)
}

function Get-ClientArguments([string]$ProxyUrl) {
    $bypass = '<-loopback>;localhost;*.localhost;127.0.0.1;::1;10.*;169.254.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;*.local'
    return @("--proxy-server=$ProxyUrl", "--proxy-bypass-list=$bypass", '--disable-quic')
}

function Set-LauncherProxyEnvironment([string]$ProxyUrl) {
    foreach ($name in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY')) {
        [Environment]::SetEnvironmentVariable($name, $ProxyUrl, 'Process')
    }
    # Narrow the inherited bypass list; never preserve wildcard/remote exclusions.
    [Environment]::SetEnvironmentVariable('NO_PROXY', 'localhost,127.0.0.1,::1', 'Process')
}

function Write-NetworkDiagnostics($Config) {
    try {
        $accelerator = @(Get-Process -Name GuGuai -ErrorAction SilentlyContinue)
        Write-Host "GuGuai accelerator running: $($accelerator.Count -gt 0)"
        if ($Config.ProxyHost -in @('127.0.0.1', 'localhost', '::1')) {
            foreach ($listener in @(Get-NetTCPConnection -LocalPort $Config.ProxyPort -State Listen -ErrorAction SilentlyContinue)) {
                $owner = Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue
                Write-Host "Proxy listener: $($listener.LocalAddress):$($listener.LocalPort); PID $($listener.OwningProcess); $($owner.ProcessName)"
            }
        }
        $system = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        Write-Host "Windows system proxy enabled: $($system.ProxyEnable -eq 1); PAC configured: $([bool]$system.AutoConfigURL)"
    } catch { Write-Host 'Some network diagnostics were unavailable.' }
}

function Initialize-PackagedApplicationSupport {
    if (-not ('ChatGptV2rayN.PackagedAppLauncher' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ChatGptV2rayN {
    [Flags]
    public enum ActivateOptions { None = 0 }

    [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IApplicationActivationManager {
        [PreserveSig]
        int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
            [MarshalAs(UnmanagedType.LPWStr)] string arguments, ActivateOptions options, out uint processId);
    }

    [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
    class ApplicationActivationManager { }

    public static class PackagedAppLauncher {
        public static uint Activate(string appUserModelId, string arguments) {
            var manager = (IApplicationActivationManager)new ApplicationActivationManager();
            uint processId;
            int result = manager.ActivateApplication(appUserModelId, arguments, ActivateOptions.None, out processId);
            if (result < 0) Marshal.ThrowExceptionForHR(result);
            return processId;
        }
    }
}
'@
    }
}

function Start-PackagedApplication([string]$Aumid, [string[]]$Arguments) {
    Initialize-PackagedApplicationSupport
    $escaped = foreach ($argument in $Arguments) {
        if ($argument -match '[\s"]') {
            '"' + $argument.Replace('"', '\"') + '"'
        } else {
            $argument
        }
    }
    $argumentLine = $escaped -join ' '
    return [ChatGptV2rayN.PackagedAppLauncher]::Activate($Aumid, $argumentLine)
}

function Get-ChatGptInstallation {
    # The current Codex Store package still uses ChatGPT.exe. Keep legacy support.
    $packageNames = @('OpenAI.Codex', 'OpenAI.ChatGPT-Desktop')
    $packages = foreach ($packageName in $packageNames) {
        Get-AppxPackage -Name $packageName -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending
    }

    foreach ($package in @($packages)) {
        $relativePaths = New-Object System.Collections.Generic.List[string]
        $applicationId = $null

        try {
            $manifest = Get-AppxPackageManifest -Package $package
            foreach ($application in @($manifest.Package.Applications.Application)) {
                $manifestExe = [string]$application.Executable
                if ($manifestExe -and ($application.Id -eq 'App' -or $manifestExe -match '(?i)(ChatGPT|Codex)\.exe$')) {
                    $relativePaths.Add($manifestExe.Replace('/', '\'))
                    if (-not $applicationId) {
                        $applicationId = [string]$application.Id
                    }
                }
            }
        } catch {
            # Known paths below are sufficient when manifest access is restricted.
        }

        foreach ($knownPath in @('app\ChatGPT.exe', 'ChatGPT.exe', 'app\Codex.exe', 'Codex.exe')) {
            if (-not $relativePaths.Contains($knownPath)) {
                $relativePaths.Add($knownPath)
            }
        }

        foreach ($relativePath in $relativePaths) {
            $exe = Join-Path $package.InstallLocation $relativePath
            if (Test-Path -LiteralPath $exe -PathType Leaf) {
                return [pscustomobject]@{
                    Package       = $package
                    ExePath       = $exe
                    ApplicationId = $applicationId
                    Aumid         = if ($applicationId) { "$($package.PackageFamilyName)!$applicationId" } else { $null }
                }
            }
        }
    }

    return $null
}

function Get-RunningChatGptMainProcess($Installation) {
    # Store updates can leave the previous package's main process running.
    # Match this package across versions as well as its current executable.
    # Chromium's main process has no --type switch.
    $exePath = $Installation.ExePath
    $exeName = [System.IO.Path]::GetFileName($exePath).Replace("'", "''")
    $packageRoot = Split-Path -Parent $Installation.Package.InstallLocation
    $relativeExe = $exePath.Substring($Installation.Package.InstallLocation.Length).TrimStart('\')
    $packagePrefix = Join-Path $packageRoot ($Installation.Package.Name + '_')
    $versionedExePattern = '^' + [regex]::Escape($packagePrefix) + '[^\\]+\\' + [regex]::Escape($relativeExe) + '$'
    Get-CimInstance Win32_Process -Filter "Name='$exeName'" -ErrorAction Stop |
        Where-Object {
            ($_.ExecutablePath -ieq $exePath -or $_.ExecutablePath -imatch $versionedExePattern) -and
            $_.CommandLine -notmatch '(?:^|\s)--type(?:=|\s)'
        }
}

function Test-RunningProxy($Process, [string]$ProxyUrl) {
    $expected = '--proxy-server=' + $ProxyUrl
    return $Process.CommandLine -match ('(?:^|[\s"])' + [regex]::Escape($expected) + '(?=$|[\s"])')
}

function Show-ChatGptWindow($Installation, [object[]]$Processes, [string]$ProxyUrl) {
    # Package activation also recreates a window when the app is in the tray.
    # Always include proxy switches: an update can replace the process between
    # our initial query and activation, turning a foreground request into a launch.
    $activated = $false
    if ($Installation.Aumid) {
        $null = Start-PackagedApplication -Aumid $Installation.Aumid -Arguments (Get-ClientArguments -ProxyUrl $ProxyUrl)
        $activated = $true
    }
    if (-not ('ChatGptV2rayN.WindowActivator' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace ChatGptV2rayN {
    public static class WindowActivator {
        delegate bool EnumProc(IntPtr hwnd, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr data);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint command);
        [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int command);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool AttachThreadInput(uint from, uint to, bool attach);
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
        public static bool Show(uint[] processIds) {
            var targets = new HashSet<uint>(processIds);
            var windows = new List<IntPtr>();
            EnumWindows(delegate(IntPtr hwnd, IntPtr data) {
                uint pid;
                GetWindowThreadProcessId(hwnd, out pid);
                if (targets.Contains(pid) && IsWindowVisible(hwnd) && GetWindow(hwnd, 4) == IntPtr.Zero)
                    windows.Add(hwnd);
                return true;
            }, IntPtr.Zero);
            foreach (var hwnd in windows) {
                // Preserve maximized state; restore only a minimized window.
                if (IsIconic(hwnd)) ShowWindowAsync(hwnd, 9);
                if (SetForegroundWindow(hwnd)) return true;
                uint ignored;
                uint foregroundThread = GetWindowThreadProcessId(GetForegroundWindow(), out ignored);
                uint currentThread = GetCurrentThreadId();
                bool attached = foregroundThread != 0 && foregroundThread != currentThread &&
                    AttachThreadInput(currentThread, foregroundThread, true);
                try {
                    BringWindowToTop(hwnd);
                    if (SetForegroundWindow(hwnd)) return true;
                } finally {
                    if (attached) AttachThreadInput(currentThread, foregroundThread, false);
                }
            }
            return false;
        }
    }
}
'@
    }
    $ids = [uint32[]]@($Processes | ForEach-Object { $_.ProcessId })
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if ($activated) {
            $current = @(Get-RunningChatGptMainProcess -Installation $Installation)
            if ($current.Count -gt 0) { $ids = [uint32[]]@($current | ForEach-Object { $_.ProcessId }) }
        }
        if ([ChatGptV2rayN.WindowActivator]::Show($ids)) {
            Write-Host 'Existing client window brought to the foreground.'
            return
        }
        Start-Sleep -Milliseconds 250
    }
    if ($activated) {
        Write-Host 'Client activated. Windows kept focus in another window; select ChatGPT from the taskbar.' -ForegroundColor Yellow
        return
    }
    throw 'The client was activated, but Windows did not allow its window to be brought to the foreground.'
}

$config = Get-LauncherConfig
if (-not $CheckOnly) {
    try {
        $logDir = Join-Path $PSScriptRoot 'logs'
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        $logPath = Join-Path $logDir ('Launcher-{0}-{1}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $PID)
        Start-Transcript -LiteralPath $logPath -Force | Out-Null
        Write-Host "Launcher $launcherVersion | Log: $logPath"
    } catch {
        Write-Host "Could not create diagnostic log: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
$proxyHostForUrl = $config.ProxyHost
if ($proxyHostForUrl.Contains(':') -and -not $proxyHostForUrl.StartsWith('[')) {
    $proxyHostForUrl = "[$proxyHostForUrl]"
}
$proxyUrl = '{0}://{1}:{2}' -f $config.ProxyScheme, $proxyHostForUrl, $config.ProxyPort
if (-not $CheckOnly) { Set-LauncherProxyEnvironment -ProxyUrl $proxyUrl }
Write-NetworkDiagnostics -Config $config

$installation = Get-ChatGptInstallation
if (-not $installation) {
    Stop-WithMessage 'The Codex/ChatGPT desktop app was not found. Install or update it from Microsoft Store first.'
}

$running = @(Get-RunningChatGptMainProcess -Installation $installation)
if (-not $CheckOnly) { Update-LauncherShortcutIcons -Installation $installation }
if (-not $CheckOnly) {
    Write-Host "Installed package: $($installation.Package.Name) $($installation.Package.Version)"
    foreach ($instance in $running) {
        $instanceProxy = if (Test-RunningProxy -Process $instance -ProxyUrl $proxyUrl) { 'matching proxy argument' } else { 'proxy argument missing or different' }
        $instanceVersion = if ($instance.ExecutablePath -ieq $installation.ExePath) { 'current package' } else { 'previous package' }
        Write-Host "Existing main process $($instance.ProcessId): $instanceVersion; $instanceProxy; $($instance.ExecutablePath)"
    }
}

# A normal application click must not depend on API/network availability or on
# another launcher's mutex. Do this before either connectivity check.
if (-not $CheckOnly -and $running.Count -gt 0) {
    $needsRestart = @($running | Where-Object {
        $_.ExecutablePath -ine $installation.ExePath -or -not (Test-RunningProxy -Process $_ -ProxyUrl $proxyUrl)
    }).Count -gt 0
    if (-not $needsRestart) {
        if (-not $Startup) { Show-ChatGptWindow -Installation $installation -Processes $running -ProxyUrl $proxyUrl }
        Write-Host 'Codex/ChatGPT is already running with the configured proxy argument.' -ForegroundColor Green
        exit 0
    }
}

if (-not $CheckOnly) {
    $launcherMutex = New-Object System.Threading.Mutex($false, 'Local\ChatGPT-v2rayN-Launcher')
    try { $ownsLauncherMutex = $launcherMutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $ownsLauncherMutex = $true }
    if (-not $ownsLauncherMutex) {
        Write-Host 'Another proxy launcher is already handling startup.'
        exit 0
    }
}

$openAiCheck = Wait-ProxyReady -Config $config -ProxyUrl $proxyUrl -WaitForStartup ([bool]($Startup -and -not $CheckOnly)) -SingleCheck:$CheckOnly
if (-not $openAiCheck.Passed) {
    Stop-WithMessage $openAiCheck.Detail
}

if ($CheckOnly) {
    Initialize-PackagedApplicationSupport
    Write-Host 'Codex/ChatGPT installation and proxy connectivity checks passed.' -ForegroundColor Green
    Write-Host "Launcher: $launcherVersion"
    Write-Host "Proxy:   $proxyUrl"
    Write-Host "OpenAI:  $($openAiCheck.Status) - $($openAiCheck.Detail)"
    Write-Host "Package: $($installation.Package.Name) $($installation.Package.Version)"
    Write-Host "App:     $($installation.ExePath)"
    Write-Host "AUMID:   $($installation.Aumid)"
    $runtimeFile = Join-Path (Split-Path -Parent $installation.ExePath) 'resources\owl-electron-app.json'
    if (Test-Path -LiteralPath $runtimeFile -PathType Leaf) {
        Write-Host 'Runtime: Owl/Chromium'
    }
    Write-Host 'Scope:   ChatGPT process only; Windows and v2rayN settings are not modified.'
    $previousVersion = @($running | Where-Object { $_.ExecutablePath -ine $installation.ExePath })
    if ($previousVersion.Count -gt 0) {
        Write-Host 'Process: A previous client version is still running. Fully quit it before starting the updated client.' -ForegroundColor Yellow
        $previousVersion | ForEach-Object { Write-Host "Old app: $($_.ExecutablePath)" }
        exit 2
    }
    if ($running.Count -eq 0) {
        Write-Host 'Process: Not running; ready for a cold start.'
    } elseif (@($running | Where-Object { -not (Test-RunningProxy -Process $_ -ProxyUrl $proxyUrl) }).Count -gt 0) {
        Write-Host 'Process: Running WITHOUT the configured proxy arguments.' -ForegroundColor Yellow
        Write-Host 'Double-click the desktop proxy shortcut, then fully quit Codex/ChatGPT from its tray menu.'
        Write-Host 'The launcher now waits for exit by default, then starts a fresh process with proxy arguments.'
        exit 2
    } else {
        Write-Host 'Process: The configured proxy argument is present (traffic routing is not verified).'
    }
    exit 0
}

if ($running.Count -gt 0) {
    if ($NoWait -or -not $WaitForExit) {
        Stop-WithMessage 'ChatGPT is already running. Fully quit it from the tray, or run ChatGPT-v2rayN.bat -WaitForExit and then quit it yourself. An existing process cannot pick up new proxy arguments.'
    }
    Write-Host 'Codex/ChatGPT is running without the requested proxy, or is an older version.' -ForegroundColor Yellow
    Write-Host 'Save your work, then choose Quit/Exit from the Codex/ChatGPT system tray menu.' -ForegroundColor Yellow
    Write-Host 'Closing the app window alone may leave the background process running.' -ForegroundColor Yellow
    $waitDescription = if ($config.ExitWaitSeconds -eq 0) { 'no time limit' } else { "up to $($config.ExitWaitSeconds) seconds" }
    Write-Host "The launcher will restart the app through $proxyUrl after you fully quit ($waitDescription)." -ForegroundColor Yellow
    if ($Quiet -and -not $Startup) {
        $popup = New-Object -ComObject WScript.Shell
        $null = $popup.Popup('Save your work and fully quit Codex/ChatGPT from its system tray menu. The proxy launcher will restart it automatically after you quit.', 20, 'Codex / ChatGPT proxy launcher', 64)
    }
    $deadline = if ($config.ExitWaitSeconds -gt 0) { [DateTime]::UtcNow.AddSeconds($config.ExitWaitSeconds) } else { $null }
    do {
        Start-Sleep -Seconds 2
        # Re-read the package while waiting: the Store can update it again.
        $latestInstallation = Get-ChatGptInstallation
        if ($latestInstallation) { $installation = $latestInstallation }
        $running = @(Get-RunningChatGptMainProcess -Installation $installation)
        if ($running.Count -gt 0 -and @($running | Where-Object {
            $_.ExecutablePath -ine $installation.ExePath -or -not (Test-RunningProxy -Process $_ -ProxyUrl $proxyUrl)
        }).Count -eq 0) {
            Write-Host 'A current client with the configured proxy started while waiting.'
            if (-not $Startup) { Show-ChatGptWindow -Installation $installation -Processes $running -ProxyUrl $proxyUrl }
            exit 0
        }
    } while ($running.Count -gt 0 -and ($null -eq $deadline -or [DateTime]::UtcNow -lt $deadline))
    if ($running.Count -gt 0) {
        Stop-WithMessage 'ChatGPT is still running. No processes were terminated. Fully quit it and try again.'
    }
    # A Store update can replace the package while we are waiting.
    $installation = Get-ChatGptInstallation
    if (-not $installation) {
        Stop-WithMessage 'ChatGPT installation changed while waiting. Finish the Store update and try again.'
    }
    if (@(Get-RunningChatGptMainProcess -Installation $installation).Count -gt 0) {
        Stop-WithMessage 'ChatGPT restarted during the update. Fully quit it and try again so the proxy arguments can take effect.'
    }
    # The proxy may have stopped or become unusable while the old process exited.
    $openAiCheck = Wait-ProxyReady -Config $config -ProxyUrl $proxyUrl -WaitForStartup ([bool]$Startup)
    if (-not $openAiCheck.Passed) {
        Stop-WithMessage "Proxy became unavailable while waiting: $($openAiCheck.Detail)"
    }
}

# Refresh after a login-time wait: another startup source may have raced us.
$installation = Get-ChatGptInstallation
if (-not $installation) { Stop-WithMessage 'Client installation is no longer available.' }
Update-LauncherShortcutIcons -Installation $installation
$running = @(Get-RunningChatGptMainProcess -Installation $installation)
if ($running.Count -gt 0) {
    if (@($running | Where-Object { $_.ExecutablePath -ine $installation.ExePath -or -not (Test-RunningProxy -Process $_ -ProxyUrl $proxyUrl) }).Count -eq 0) {
        if (-not $Startup) { Show-ChatGptWindow -Installation $installation -Processes $running -ProxyUrl $proxyUrl }
        exit 0
    }
    Stop-WithMessage 'A client without the requested proxy started concurrently. Fully quit it and try again.'
}

$arguments = Get-ClientArguments -ProxyUrl $proxyUrl

try {
    if ($installation.Aumid) {
        # MSIX applications must be activated with their package identity. Starting
        # the executable directly can create a process successfully, then make the
        # application fail with APPMODEL_ERROR_NO_PACKAGE (15700).
        $processId = Start-PackagedApplication -Aumid $installation.Aumid -Arguments $arguments
        Write-Host "Activated packaged ChatGPT process $processId. Checking startup arguments..."
    } else {
        # Keep direct launch for legacy/unpackaged installations whose manifest
        # cannot provide an application ID.
        $process = Start-Process -FilePath $installation.ExePath -ArgumentList $arguments -WorkingDirectory (Split-Path -Parent $installation.ExePath) -PassThru
        Write-Host "Started ChatGPT process $($process.Id). Checking startup arguments..."
    }
    $deadline = [DateTime]::UtcNow.AddSeconds($config.LaunchVerifySeconds)
    $verified = $false
    do {
        Start-Sleep -Milliseconds 500
        $started = @(Get-RunningChatGptMainProcess -Installation $installation)
        if (@($started | Where-Object { $_.ExecutablePath -ieq $installation.ExePath -and (Test-RunningProxy -Process $_ -ProxyUrl $proxyUrl) }).Count -gt 0) {
            $verified = $true
            break
        }
    } while ([DateTime]::UtcNow -lt $deadline)
    if (-not $verified) {
        throw "Activation returned, but no current ChatGPT main process with the configured proxy argument was found within $($config.LaunchVerifySeconds) seconds. The client may have exited, been updated, or discarded the arguments. Run Launcher.ps1 -CheckOnly and inspect the startup log."
    }
    Write-Host 'ChatGPT startup verified: the configured proxy argument is present.' -ForegroundColor Green
    exit 0
} catch {
    Stop-WithMessage "Could not start ChatGPT: $($_.Exception.Message)"
}
