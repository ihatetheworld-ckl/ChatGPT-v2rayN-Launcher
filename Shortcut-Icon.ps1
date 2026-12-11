# Shared by the installer and launcher. No client processes are started here.
function Get-LauncherIconPath($Installation, [string]$CacheDirectory, [ref]$Changed) {
    if ($null -ne $Changed) { $Changed.Value = $false }
    $theme = 'light'
    try {
        $settings = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop
        if ($settings.AppsUseLightTheme -eq 0) { $theme = 'dark' }
    } catch { }
    $resources = Join-Path (Split-Path -Parent $Installation.ExePath) 'resources'
    $bytes = $null
    foreach ($name in @("chatgpt-app-$theme.ico", 'icon-chatgpt.ico')) {
        $source = Join-Path $resources $name
        if (Test-Path -LiteralPath $source -PathType Leaf) {
            # Writing bytes avoids copying WindowsApps encryption attributes and
            # retains every resolution of the official multi-frame icon.
            $bytes = [IO.File]::ReadAllBytes($source)
            break
        }
    }
    if ($null -eq $bytes) {
        Add-Type -AssemblyName System.Drawing
        $icon = [Drawing.Icon]::ExtractAssociatedIcon($Installation.ExePath)
        if (-not $icon) { throw 'No client icon is available.' }
        $stream = New-Object IO.MemoryStream
        try { $icon.Save($stream); $bytes = $stream.ToArray() }
        finally { $stream.Dispose(); $icon.Dispose() }
    }
    if ($bytes.Length -lt 22 -or [BitConverter]::ToUInt16($bytes, 0) -ne 0 -or
        [BitConverter]::ToUInt16($bytes, 2) -ne 1 -or [BitConverter]::ToUInt16($bytes, 4) -lt 1) {
        throw 'The client icon resource is invalid; keeping the previous shortcut icon.'
    }
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $digest = ([BitConverter]::ToString($hash.ComputeHash($bytes))).Replace('-', '').Substring(0, 12) }
    finally { $hash.Dispose() }
    $version = ([string]$Installation.Package.Version) -replace '[^a-zA-Z0-9._-]', '_'
    $path = Join-Path $CacheDirectory "ChatGPT-$version-$theme-$digest.ico"
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $cached = [IO.File]::ReadAllBytes($path)
        if ([Convert]::ToBase64String($cached) -eq [Convert]::ToBase64String($bytes)) { return $path }
    }
    New-Item -ItemType Directory -Path $CacheDirectory -Force | Out-Null
    $temporary = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllBytes($temporary, $bytes)
        Move-Item -LiteralPath $temporary -Destination $path -Force
        if ($null -ne $Changed) { $Changed.Value = $true }
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
    return $path
}

function Send-LauncherIconNotification([string[]]$Paths) {
    if (-not ('ChatGptV2rayN.ShortcutIconRefresh' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ChatGptV2rayN {
    public static class ShortcutIconRefresh {
        [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
        public static extern void SHChangeNotify(uint eventId, uint flags,
            [MarshalAs(UnmanagedType.LPWStr)] string item1,
            [MarshalAs(UnmanagedType.LPWStr)] string item2);
    }
}
'@
    }
    foreach ($path in $Paths) {
        [ChatGptV2rayN.ShortcutIconRefresh]::SHChangeNotify(0x2000, 0x1005, $path, $null)
        [ChatGptV2rayN.ShortcutIconRefresh]::SHChangeNotify(0x1000, 0x1005, (Split-Path -Parent $path), $null)
    }
}

function Update-LauncherShortcutIcons($Installation, [string]$CacheDirectory, [string[]]$ShortcutPaths) {
    try {
        if (-not $CacheDirectory) { $CacheDirectory = Join-Path $env:LOCALAPPDATA 'ChatGPT-v2rayN-Launcher' }
        if ($null -eq $ShortcutPaths) {
            $ShortcutPaths = @(
                (Join-Path ([Environment]::GetFolderPath('Desktop')) 'ChatGPT (v2rayN).lnk'),
                (Join-Path ([Environment]::GetFolderPath('Startup')) 'ChatGPT (v2rayN).lnk')
            )
        }
        $existing = @($ShortcutPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
        if ($existing.Count -eq 0) { return }
        $cacheChanged = $false
        $iconPath = Get-LauncherIconPath -Installation $Installation -CacheDirectory $CacheDirectory -Changed ([ref]$cacheChanged)
        $shell = New-Object -ComObject WScript.Shell
        foreach ($path in $existing) {
            $shortcut = $shell.CreateShortcut($path)
            $shortcutChanged = $shortcut.IconLocation -ine ($iconPath + ',0')
            if ($shortcutChanged) {
                # Preserve target, arguments, window style and user description.
                $shortcut.IconLocation = $iconPath + ',0'
                $shortcut.Save()
            }
            if ($shortcutChanged -or $cacheChanged) {
                Send-LauncherIconNotification -Paths @($iconPath, $path)
                Write-Host "Shortcut icon refreshed: $path"
            }
        }
    } catch {
        # Cosmetic failures must not prevent proxy startup or window activation.
        Write-Host "Could not refresh shortcut icon: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
