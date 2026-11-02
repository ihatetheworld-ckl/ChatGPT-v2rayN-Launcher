$ErrorActionPreference = 'Stop'
$source = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'Launcher.ps1')
$marker = '$config = Get-LauncherConfig'
$offset = $source.IndexOf($marker, [StringComparison]::Ordinal)
if ($offset -lt 0) { throw 'Launcher runtime entry was not found.' }
$prefix = $source.Substring(0, $offset)
$runtime = $source.Substring($offset)
$testDir = Join-Path $PSScriptRoot ('.launcher-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testDir | Out-Null

# Execute the real control flow in isolated PowerShell processes. Replace only
# OS/network boundaries so these checks cannot activate or close the desktop app.
$mocks = @'
$script:queries = 0
$script:activated = $false
$script:tcpCalls = 0
$script:apiCalls = 0
function Get-LauncherConfig {
    $verifySeconds = if ($env:LAUNCHER_TEST_CASE -eq 'ArgumentsLost') { 1 } else { 30 }
    $waitSeconds = if ($env:LAUNCHER_TEST_CASE -eq 'StartupTimeout') { 1 } else { 0 }
    [pscustomobject]@{ ProxyHost='127.0.0.1'; ProxyPort=10808; ProxyScheme='http'; ConnectTimeoutMs=2000; ExitWaitSeconds=10; StartupWaitSeconds=$waitSeconds; LaunchVerifySeconds=$verifySeconds }
}
function Test-TcpPort {
    $script:tcpCalls++
    if ($env:LAUNCHER_TEST_CASE -in @('AlreadyProxiedOffline','StartupExisting')) { throw 'Existing instance must bypass network probes.' }
    if ($env:LAUNCHER_TEST_CASE -eq 'StartupRetry' -and $script:tcpCalls -eq 1) { return $false }
    if ($env:LAUNCHER_TEST_CASE -eq 'ProxyDropsAfterExit' -and $script:tcpCalls -eq 2) { return $false }
    return ($env:LAUNCHER_TEST_CASE -notin @('PortClosed','StartupTimeout'))
}
function Test-OpenAiApiViaProxy {
    $script:apiCalls++
    $passed = $env:LAUNCHER_TEST_CASE -ne 'ApiFailed'
    if ($env:LAUNCHER_TEST_CASE -eq 'StartupApiRetry' -and $script:apiCalls -lt 3) { $passed = $false }
    [pscustomobject]@{ Passed=$passed; Status='Mock HTTP'; Detail='mock' }
}
function Initialize-PackagedApplicationSupport {}
function Start-Transcript {}
function Start-Sleep {}
function Get-ChatGptInstallation {
    [pscustomobject]@{
        ExePath='C:\Mock\OpenAI.Codex_2\app\ChatGPT.exe'
        Aumid='Mock!App'
        Package=[pscustomobject]@{ Name='OpenAI.Codex'; Version='2.0'; InstallLocation='C:\Mock\OpenAI.Codex_2' }
    }
}
function Get-RunningChatGptMainProcess {
    $script:queries++
    $line='ChatGPT.exe --proxy-server=http://127.0.0.1:10808'
    $path='C:\Mock\OpenAI.Codex_2\app\ChatGPT.exe'
    if ($env:LAUNCHER_TEST_CASE -eq 'ProxyRecovered' -and $script:queries -gt 1) {
        return [pscustomobject]@{ ProcessId=12345; ExecutablePath=$path; CommandLine=$line }
    }
    if ($script:activated -or $env:LAUNCHER_TEST_CASE -in @('AlreadyProxied','AlreadyProxiedOffline','StartupExisting')) {
        if ($env:LAUNCHER_TEST_CASE -eq 'ArgumentsLost') { $line='ChatGPT.exe' }
        return [pscustomobject]@{ ProcessId=12345; ExecutablePath=$path; CommandLine=$line }
    }
    if ($script:queries -eq 1 -and $env:LAUNCHER_TEST_CASE -in @('WaitForExit','OldVersion','NoWait','CheckOnly','ProxyRecovered','ProxyDropsAfterExit')) {
        if ($env:LAUNCHER_TEST_CASE -eq 'OldVersion') { $path='C:\Mock\OpenAI.Codex_1\app\ChatGPT.exe' }
        else { $line='ChatGPT.exe' }
        return [pscustomobject]@{ ProcessId=12345; ExecutablePath=$path; CommandLine=$line }
    }
}
function Start-PackagedApplication {
    param([string]$Aumid, [string[]]$Arguments)
    if ($env:LAUNCHER_TEST_CASE -in @('AlreadyProxied','AlreadyProxiedOffline','ProxyRecovered')) {
        if ($Arguments.Count -ne 0) { throw 'Existing instance should only be activated.' }
        Write-Host 'MOCK_REUSE'
    } else {
        if ($env:LAUNCHER_TEST_CASE -eq 'StartupApiRetry' -and $script:apiCalls -lt 3) { throw 'Started before proxy API became usable.' }
        if ($env:LAUNCHER_TEST_CASE -eq 'ProxyDropsAfterExit' -and ($script:tcpCalls -lt 3 -or $script:apiCalls -lt 2)) { throw 'Started without rechecking the recovered proxy.' }
        if ($Arguments -notcontains '--proxy-server=http://127.0.0.1:10808') { throw 'Proxy argument missing.' }
        if ($Arguments -notcontains '--disable-quic') { throw 'QUIC argument missing.' }
        $script:activated = $true
        Write-Host 'MOCK_LAUNCH'
    }
    return 12345
}
function Show-ChatGptWindow {
    param($Installation, [object[]]$Processes)
    if ($Processes.Count -ne 1 -or $Processes[0].ProcessId -ne 12345) { throw 'Incorrect foreground target.' }
    $null = Start-PackagedApplication -Aumid $Installation.Aumid -Arguments @()
    Write-Host 'MOCK_FOREGROUND'
}
if ($env:LAUNCHER_TEST_CASE -eq 'NoWait') { $NoWait = $true }
if ($env:LAUNCHER_TEST_CASE -eq 'CheckOnly') { $CheckOnly = $true }
if ($env:LAUNCHER_TEST_CASE -in @('StartupExisting','StartupRetry','StartupApiRetry','StartupTimeout','ProxyDropsAfterExit')) { $Startup = $true }
'@

try {
    $tokens=$null; $errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
    foreach ($definition in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in @('Initialize-PackagedApplicationSupport','Start-PackagedApplication','Show-ChatGptWindow') }, $false)) {
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    Initialize-PackagedApplicationSupport
    try {
        Show-ChatGptWindow -Installation ([pscustomobject]@{Aumid=$null}) -Processes @()
        throw 'Empty window set unexpectedly succeeded.'
    } catch {
        if ($_.Exception.Message -notmatch 'Windows did not allow') { throw }
    }
    Write-Host 'PASS WindowsInterop (actual C# compilation and PowerShell 5.1 types)'
    # Exercise the real HTTP response classification without an external service.
    $probeDefinition = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-OpenAiApiViaProxy' }, $false).Extent.Text
    & {
        param([string]$definition)
        . ([scriptblock]::Create($definition))
        function Get-Command { [pscustomobject]@{ Source='Invoke-FakeCurl' } }
        function Invoke-FakeCurl { $global:LASTEXITCODE = 0; return "__STATUS__$script:fakeStatus" }
        foreach ($status in @(200, 401, 301, 400, 403, 407, 500)) {
            $script:fakeStatus = $status
            $result = Test-OpenAiApiViaProxy -ProxyUrl 'http://127.0.0.1:10808' -TimeoutMs 2000
            $expected = $status -in @(200, 401)
            if ($result.Passed -ne $expected) { throw "Unexpected proxy readiness for HTTP $status." }
        }
    } $probeDefinition
    Write-Host 'PASS ProxyHttpClassification (2xx and 401 accepted; redirects and errors rejected)'
    $testPath = Join-Path $testDir 'Launcher.ps1'
    ($prefix + "`r`n" + $mocks + "`r`n" + $runtime) | Set-Content -LiteralPath $testPath -Encoding UTF8
    $powerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $cases = @(
        @{ Name='ColdStart'; Code=0; Match='MOCK_LAUNCH' },
        @{ Name='WaitForExit'; Code=0; Match='MOCK_LAUNCH' },
        @{ Name='OldVersion'; Code=0; Match='MOCK_LAUNCH' },
        @{ Name='ProxyRecovered'; Code=0; Match='MOCK_FOREGROUND' },
        @{ Name='AlreadyProxied'; Code=0; Match='MOCK_REUSE' },
        @{ Name='AlreadyProxiedOffline'; Code=0; Match='MOCK_FOREGROUND' },
        @{ Name='StartupExisting'; Code=0; Match='already running' },
        @{ Name='StartupRetry'; Code=0; Match='MOCK_LAUNCH' },
        @{ Name='StartupApiRetry'; Code=0; Match='MOCK_LAUNCH' },
        @{ Name='StartupTimeout'; Code=1; Match='Cannot connect' },
        @{ Name='ProxyDropsAfterExit'; Code=0; Match='MOCK_LAUNCH' },
        @{ Name='NoWait'; Code=1; Match='already running' },
        @{ Name='CheckOnly'; Code=2; Match='WITHOUT' },
        @{ Name='PortClosed'; Code=1; Match='Cannot connect' },
        @{ Name='ApiFailed'; Code=1; Match='proxy check failed' },
        @{ Name='ArgumentsLost'; Code=1; Match='no current ChatGPT main process' }
    )
    foreach ($case in $cases) {
        $env:LAUNCHER_TEST_CASE = $case.Name
        $output = (& $powerShellExe -NoProfile -ExecutionPolicy Bypass -File $testPath 2>&1 | Out-String)
        $code = $LASTEXITCODE
        if ($code -ne $case.Code -or $output -notmatch $case.Match) {
            throw "$($case.Name): expected exit $($case.Code) and '$($case.Match)', got $code.`n$output"
        }
        if ($case.Code -ne 0 -and $case.Name -ne 'ArgumentsLost' -and $output -match 'MOCK_LAUNCH|MOCK_REUSE') {
            throw "$($case.Name): unexpectedly activated the app."
        }
        if ($case.Name -eq 'StartupExisting' -and $output -match 'MOCK_FOREGROUND|MOCK_REUSE|MOCK_LAUNCH') {
            throw 'Login startup must not steal focus from an existing client.'
        }
        if ($case.Name -eq 'ProxyRecovered' -and $output -match 'MOCK_LAUNCH') {
            throw 'A client that recovered while waiting must not be relaunched.'
        }
        Write-Host "PASS $($case.Name) (exit $code)"
    }

    # Exercise the actual WSH -> hidden PowerShell boundary, without the app.
    $hiddenProbe = @'
param([switch]$Quiet, [switch]$Startup)
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class ConsoleProbe { [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd); }'
[pscustomobject]@{ Quiet=[bool]$Quiet; Startup=[bool]$Startup; Visible=[ConsoleProbe]::IsWindowVisible([ConsoleProbe]::GetConsoleWindow()) } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'hidden-result.json')
'@
    $hiddenProbe | Set-Content -LiteralPath $testPath -Encoding UTF8
    $testVbs = Join-Path $testDir 'Launch-Hidden.vbs'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Launch-Hidden.vbs') -Destination $testVbs
    $hostProcess = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wscript.exe') -ArgumentList ('//B //Nologo "' + $testVbs + '" -Startup') -WindowStyle Hidden -PassThru
    if (-not $hostProcess.WaitForExit(15000)) {
        $hostProcess.Kill()
        throw 'WSH probe timed out. Run this desktop integration test outside the sandbox.'
    }
    $probeResult = Join-Path $testDir 'hidden-result.json'
    $probeDeadline = [DateTime]::UtcNow.AddSeconds(15)
    while (-not (Test-Path -LiteralPath $probeResult) -and [DateTime]::UtcNow -lt $probeDeadline) { Start-Sleep -Milliseconds 200 }
    $probe = Get-Content -Raw -LiteralPath $probeResult | ConvertFrom-Json
    if (-not $probe.Quiet -or -not $probe.Startup -or $probe.Visible) { throw 'Hidden launcher probe failed.' }
    Write-Host 'PASS HiddenWSH (quiet, startup flag, no visible console)'
} finally {
    Remove-Item Env:LAUNCHER_TEST_CASE -ErrorAction SilentlyContinue
    $resolvedTestDir = [IO.Path]::GetFullPath($testDir)
    $expectedParent = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\') + '\'
    if (-not $resolvedTestDir.StartsWith($expectedParent, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Refusing to remove a test directory outside the workspace.'
    }
    Remove-Item -LiteralPath $resolvedTestDir -Recurse -Force
}
