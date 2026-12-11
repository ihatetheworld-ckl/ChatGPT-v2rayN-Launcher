$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Shortcut-Icon.ps1')
$testRoot = Join-Path $PSScriptRoot ('.launcher-test-icon-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
try {
    Add-Type -AssemblyName System.Drawing
    $resourceDir = Join-Path $testRoot 'package\app\resources'
    New-Item -ItemType Directory -Path $resourceDir -Force | Out-Null
    $stream = New-Object IO.MemoryStream
    try { [Drawing.SystemIcons]::Application.Save($stream); $bytes = $stream.ToArray() }
    finally { $stream.Dispose() }
    foreach ($name in @('chatgpt-app-light.ico', 'chatgpt-app-dark.ico')) {
        [IO.File]::WriteAllBytes((Join-Path $resourceDir $name), $bytes)
    }
    $installation = [pscustomobject]@{
        ExePath=(Join-Path $testRoot 'package\app\ChatGPT.exe')
        Package=[pscustomobject]@{Version='1.0'}
    }
    $cacheDir = Join-Path $testRoot 'cache'
    $shortcutPath = Join-Path $testRoot 'ChatGPT test.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $shortcut.Arguments = '//B "C:\test path\Launch-Hidden.vbs" -Startup'
    $shortcut.Description = 'Keep this custom description'
    $shortcut.IconLocation = 'C:\UninstalledPackage\ChatGPT.exe,0'
    $shortcut.WindowStyle = 7
    $shortcut.Save()
    $original = $shell.CreateShortcut($shortcutPath)
    Update-LauncherShortcutIcons -Installation $installation -CacheDirectory $cacheDir -ShortcutPaths @($shortcutPath)
    $current = $shell.CreateShortcut($shortcutPath)
    $cachedPath = $current.IconLocation -replace ',0$', ''
    if (-not (Test-Path -LiteralPath $cachedPath) -or (Get-FileHash $cachedPath).Hash -ne (Get-FileHash (Join-Path $resourceDir 'chatgpt-app-light.ico')).Hash) { throw 'Cached icon does not match the official resource.' }
    foreach ($property in @('TargetPath','Arguments','Description','WindowStyle')) {
        if ($original.$property -ne $current.$property) { throw "Icon repair modified $property." }
    }
    Write-Host 'PASS StaleIconPath (cached bytes and startup settings preserved)'

    $linkTime = (Get-Item -LiteralPath $shortcutPath).LastWriteTimeUtc
    $cacheTime = (Get-Item -LiteralPath $cachedPath).LastWriteTimeUtc
    Update-LauncherShortcutIcons -Installation $installation -CacheDirectory $cacheDir -ShortcutPaths @($shortcutPath)
    if ((Get-Item $shortcutPath).LastWriteTimeUtc -ne $linkTime -or (Get-Item $cachedPath).LastWriteTimeUtc -ne $cacheTime) { throw 'Healthy icon was needlessly rewritten.' }
    Write-Host 'PASS HealthyIconNoRewrite'

    $installation.Package.Version = '2.0'
    Update-LauncherShortcutIcons -Installation $installation -CacheDirectory $cacheDir -ShortcutPaths @($shortcutPath)
    $newPath = $shell.CreateShortcut($shortcutPath).IconLocation -replace ',0$', ''
    if ($newPath -eq $cachedPath -or $newPath -notlike '*ChatGPT-2.0-*') { throw 'Package update did not refresh the icon reference.' }
    Write-Host 'PASS ClientUpdateIconRefresh'

    Remove-Item -LiteralPath $newPath -Force
    Update-LauncherShortcutIcons -Installation $installation -CacheDirectory $cacheDir -ShortcutPaths @($shortcutPath)
    [IO.File]::WriteAllText($newPath, 'corrupted cache')
    Update-LauncherShortcutIcons -Installation $installation -CacheDirectory $cacheDir -ShortcutPaths @($shortcutPath)
    if ((Get-FileHash $newPath).Hash -ne (Get-FileHash (Join-Path $resourceDir 'chatgpt-app-light.ico')).Hash) { throw 'Missing or corrupted cache was not repaired.' }
    Write-Host 'PASS MissingAndCorruptedIconCache'

    foreach ($name in @('chatgpt-app-light.ico', 'chatgpt-app-dark.ico')) {
        [IO.File]::WriteAllText((Join-Path $resourceDir $name), 'invalid package icon')
    }
    $previous = $shell.CreateShortcut($shortcutPath).IconLocation
    Update-LauncherShortcutIcons -Installation $installation -CacheDirectory $cacheDir -ShortcutPaths @($shortcutPath)
    if ($shell.CreateShortcut($shortcutPath).IconLocation -ne $previous) { throw 'Invalid source replaced a usable icon.' }
    Write-Host 'PASS InvalidResourceIsNonfatal'
} finally {
    $resolved = [IO.Path]::GetFullPath($testRoot)
    $parent = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($parent, [StringComparison]::OrdinalIgnoreCase)) { throw 'Test directory escaped the workspace.' }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
