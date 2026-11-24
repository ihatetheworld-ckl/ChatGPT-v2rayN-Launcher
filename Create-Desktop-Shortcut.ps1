$ErrorActionPreference = 'Stop'

try {
    $sourceDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    $installDir = Join-Path $env:LOCALAPPDATA 'ChatGPT-v2rayN-Launcher'
    # Validate all inputs before replacing any installed scripts.
    $packageFiles = @('ChatGPT-v2rayN.bat', 'Launcher.ps1', 'README.txt', 'Launcher.config.json', 'Create-Desktop-Shortcut.ps1', 'Create-Desktop-Shortcut.bat', 'Launch-Hidden.vbs', 'Configure-Autostart.ps1')
    foreach ($name in $packageFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $sourceDir $name) -PathType Leaf)) {
            throw "Missing package file: $name"
        }
    }
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null

    if ([IO.Path]::GetFullPath($sourceDir) -ine [IO.Path]::GetFullPath($installDir)) {
        $backupDir = Join-Path $installDir ('backups\{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $PID)
        foreach ($name in $packageFiles) {
            $existing = Join-Path $installDir $name
            if (Test-Path -LiteralPath $existing -PathType Leaf) {
                New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                Copy-Item -LiteralPath $existing -Destination (Join-Path $backupDir $name) -Force
            }
        }
    }

    foreach ($name in @($packageFiles | Where-Object { $_ -ne 'Launcher.config.json' })) {
        $source = Join-Path $sourceDir $name
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "Missing package file: $name"
        }
        $destination = Join-Path $installDir $name
        if ([IO.Path]::GetFullPath($source) -ine [IO.Path]::GetFullPath($destination)) {
            Copy-Item -LiteralPath $source -Destination $destination -Force
        }
    }

    # Preserve an existing customized configuration when reinstalling/upgrading.
    $configName = 'Launcher.config.json'
    $sourceConfig = Join-Path $sourceDir $configName
    $installedConfig = Join-Path $installDir $configName
    if (-not (Test-Path -LiteralPath $sourceConfig -PathType Leaf)) {
        throw "Missing package file: $configName"
    }
    if (-not (Test-Path -LiteralPath $installedConfig -PathType Leaf)) {
        Copy-Item -LiteralPath $sourceConfig -Destination $installedConfig
    } else {
        # Add settings introduced by newer launcher versions without replacing
        # values the user has already customized.
        $defaultConfig = Get-Content -Raw -LiteralPath $sourceConfig | ConvertFrom-Json
        $currentConfig = Get-Content -Raw -LiteralPath $installedConfig | ConvertFrom-Json
        $configChanged = $false
        foreach ($property in $defaultConfig.PSObject.Properties) {
            if (-not $currentConfig.PSObject.Properties[$property.Name]) {
                $currentConfig | Add-Member -MemberType NoteProperty -Name $property.Name -Value $property.Value
                $configChanged = $true
            }
        }
        foreach ($obsoleteName in @('ProxyLoginBrowser', 'LoginProxyTimeoutSeconds', 'UseSessionSystemProxy', 'ProcessExitGraceSeconds')) {
            if ($currentConfig.PSObject.Properties[$obsoleteName]) {
                $currentConfig.PSObject.Properties.Remove($obsoleteName)
                $configChanged = $true
            }
        }
        if ($configChanged) {
            $currentConfig | ConvertTo-Json | Set-Content -LiteralPath $installedConfig -Encoding UTF8
        }
    }

    $package = $null
    foreach ($packageName in @('OpenAI.Codex', 'OpenAI.ChatGPT-Desktop')) {
        $package = Get-AppxPackage -Name $packageName -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending |
            Select-Object -First 1
        if ($package) {
            break
        }
    }
    if (-not $package) {
        throw 'The ChatGPT desktop app was not found. Install or update it from Microsoft Store first.'
    }

    $chatGptExe = $null
    try {
        $manifest = Get-AppxPackageManifest -Package $package
        $application = @($manifest.Package.Applications.Application) |
            Where-Object { $_.Id -eq 'App' -or $_.Executable -match '(?i)(ChatGPT|Codex)\.exe$' } |
            Select-Object -First 1
        if ($application) {
            $relativeExe = ([string]$application.Executable).Replace('/', '\')
            $chatGptExe = Join-Path $package.InstallLocation $relativeExe
        }
    } catch {
        # Fall back to the path used by current Store builds.
    }
    if (-not $chatGptExe) {
        $chatGptExe = Join-Path $package.InstallLocation 'app\ChatGPT.exe'
    }
    if (-not (Test-Path -LiteralPath $chatGptExe -PathType Leaf)) {
        throw "ChatGPT.exe was not found at: $chatGptExe"
    }

    # Export current paths for accelerator exclusion rules. Do not modify a
    # third-party accelerator's private configuration or stop its processes.
    $exclusionPaths = New-Object System.Collections.Generic.List[string]
    $exclusionPaths.Add($chatGptExe)
    $backend = Join-Path (Split-Path -Parent $chatGptExe) 'resources\codex.exe'
    if (Test-Path -LiteralPath $backend -PathType Leaf) { $exclusionPaths.Add($backend) }
    try {
        $configuration = Get-Content -Raw -LiteralPath $installedConfig | ConvertFrom-Json
        if ($configuration.ProxyHost -in @('127.0.0.1', 'localhost', '::1')) {
            foreach ($listener in @(Get-NetTCPConnection -LocalPort $configuration.ProxyPort -State Listen -ErrorAction SilentlyContinue)) {
                $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)" -ErrorAction SilentlyContinue
                if ($owner.ExecutablePath -and -not $exclusionPaths.Contains($owner.ExecutablePath)) { $exclusionPaths.Add($owner.ExecutablePath) }
            }
        }
        @('Executable paths for an accelerator process exclusion list, if supported:',
          'Keep these processes outside game acceleration when driver-level interception breaks the local proxy.',
          'Regenerate this file by rerunning the installer after a client update.', '') + @($exclusionPaths) |
            Set-Content -LiteralPath (Join-Path $installDir 'Accelerator-exclusions.local.txt') -Encoding UTF8
    } catch {
        Write-Host 'Could not export accelerator exclusion paths.' -ForegroundColor Yellow
    }

    # Use the packaged multi-resolution icon instead of ExtractAssociatedIcon,
    # which saves only one frame and becomes blurry when Explorer scales it.
    $theme = 'light'
    try {
        $personalize = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop
        if ([int]$personalize.AppsUseLightTheme -eq 0) {
            $theme = 'dark'
        }
    } catch {
        # The light variant is the safest default on a standard desktop.
    }

    $iconPath = Join-Path $installDir "ChatGPT-$($package.Version)-$theme.ico"
    $resourceDir = Join-Path $package.InstallLocation 'app\resources'
    $iconCandidates = @(
        (Join-Path $resourceDir "chatgpt-app-$theme.ico"),
        (Join-Path $resourceDir 'icon-chatgpt.ico')
    )
    $packagedIcon = $iconCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if ($packagedIcon) {
        try {
            Copy-Item -LiteralPath $packagedIcon -Destination $iconPath -Force
        } catch {
            # Store package resources can carry an encryption attribute that
            # Copy-Item cannot reproduce outside WindowsApps. Rewriting the
            # exact bytes keeps every ICO frame while dropping that attribute.
            $iconBytes = [System.IO.File]::ReadAllBytes($packagedIcon)
            [System.IO.File]::WriteAllBytes($iconPath, $iconBytes)
        }
    } else {
        try {
            Add-Type -AssemblyName System.Drawing
            $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($chatGptExe)
            if ($icon) {
                $stream = New-Object System.IO.FileStream($iconPath, [System.IO.FileMode]::Create)
                try {
                    $icon.Save($stream)
                } finally {
                    $stream.Close()
                    $icon.Dispose()
                }
            }
        } catch {
            Write-Host "Could not cache the ChatGPT icon: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    $desktop = [Environment]::GetFolderPath('Desktop')
    $shortcutPath = Join-Path $desktop 'ChatGPT (v2rayN).lnk'
    $hiddenLauncher = Join-Path $installDir 'Launch-Hidden.vbs'

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $shortcut.Arguments = '//B //Nologo "' + $hiddenLauncher + '"'
    $shortcut.WorkingDirectory = $installDir
    if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
        $shortcut.IconLocation = "$iconPath,0"
    } else {
        $shortcut.IconLocation = "$chatGptExe,0"
    }
    $shortcut.Description = 'Launch Codex/ChatGPT through v2rayN or bring its existing window to the foreground'
    $shortcut.WindowStyle = 7
    $shortcut.Save()

    & (Join-Path $installDir 'Configure-Autostart.ps1')

    Write-Host "Created: $shortcutPath" -ForegroundColor Green
    Write-Host "ChatGPT package: $($package.Name) $($package.Version)" -ForegroundColor Green
    Write-Host 'Existing proxy configuration was preserved if this was an upgrade.' -ForegroundColor Green
    exit 0
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
