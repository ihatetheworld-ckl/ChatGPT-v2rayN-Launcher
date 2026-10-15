param([switch]$Restore)
$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:LOCALAPPDATA 'ChatGPT-v2rayN-Launcher'
$stateFile = Join-Path $installDir 'Autostart.backup.json'
$startupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'ChatGPT (v2rayN).lnk'
$approvedPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'

if ($Restore) {
    if (-not (Test-Path -LiteralPath $stateFile)) { throw 'Autostart backup not found.' }
    $saved = Get-Content -Raw -LiteralPath $stateFile | ConvertFrom-Json
    foreach ($entry in @($saved.NativeTasks)) {
        if ($entry.HadState) {
            New-Item -Path $entry.Path -Force | Out-Null
            New-ItemProperty -LiteralPath $entry.Path -Name State -PropertyType DWord -Value ([int]$entry.State) -Force | Out-Null
        } elseif (Test-Path -LiteralPath $entry.Path) {
            Remove-ItemProperty -LiteralPath $entry.Path -Name State -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path -LiteralPath $startupLink) { Remove-Item -LiteralPath $startupLink -Force }
    if (Test-Path -LiteralPath $approvedPath) {
        Remove-ItemProperty -LiteralPath $approvedPath -Name 'ChatGPT (v2rayN).lnk' -ErrorAction SilentlyContinue
    }
    Write-Host 'Script autostart removed; original packaged-app startup states restored.'
    return
}

$hiddenLauncher = Join-Path $installDir 'Launch-Hidden.vbs'
if (-not (Test-Path -LiteralPath $hiddenLauncher -PathType Leaf)) { throw 'Install Launch-Hidden.vbs first.' }
$nativeTasks = @(
    foreach ($name in @('OpenAI.Codex', 'OpenAI.ChatGPT-Desktop')) {
        foreach ($package in @(Get-AppxPackage -Name $name)) {
            $manifest = Get-AppxPackageManifest -Package $package
            foreach ($task in $manifest.SelectNodes("//*[local-name()='StartupTask']")) {
                $path = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\' + $package.PackageFamilyName + '\' + $task.TaskId
                $state = Get-ItemProperty -LiteralPath $path -Name State -ErrorAction SilentlyContinue
                [pscustomobject]@{ Path=$path; HadState=($null -ne $state); State=if ($state) { [int]$state.State } else { $null } }
            }
        }
    }
)
if ($nativeTasks.Count -eq 0) { throw 'No packaged-app startup task was found; native startup was not changed.' }
if (-not (Test-Path -LiteralPath $stateFile)) {
    [pscustomobject]@{ NativeTasks=$nativeTasks } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $stateFile -Encoding UTF8
}

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($startupLink)
$shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
$shortcut.Arguments = '//B //Nologo "' + $hiddenLauncher + '" -Startup'
$shortcut.WorkingDirectory = $installDir
$shortcut.WindowStyle = 7
$shortcut.Description = 'Start Codex/ChatGPT through the v2rayN proxy after sign-in'
$shortcut.Save()
New-Item -Path $approvedPath -Force | Out-Null
New-ItemProperty -LiteralPath $approvedPath -Name 'ChatGPT (v2rayN).lnk' -PropertyType Binary -Value ([byte[]]@(2,0,0,0,0,0,0,0,0,0,0,0)) -Force | Out-Null
foreach ($task in $nativeTasks) {
    New-Item -Path $task.Path -Force | Out-Null
    # DisabledByUser, rather than Disabled (which the app can re-enable itself).
    New-ItemProperty -LiteralPath $task.Path -Name State -PropertyType DWord -Value 1 -Force | Out-Null
    if ((Get-ItemProperty -LiteralPath $task.Path -Name State).State -ne 1) { throw 'Could not disable original app startup.' }
}
Write-Host "Script autostart installed: $startupLink"
Write-Host 'Original packaged-app startup disabled for this Windows user.'
