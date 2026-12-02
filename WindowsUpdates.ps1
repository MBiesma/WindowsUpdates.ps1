<#
.SYNOPSIS
    Windows Update Automation Script using PSWindowsUpdate

.DESCRIPTION
    Installs available Microsoft and Windows updates, writes a timestamped log,
    and schedules a reboot when required. Update installation runs in a separate
    worker process with a hard timeout so Task Scheduler cannot remain Running
    indefinitely because of a hung PSWindowsUpdate process.

.VERSION
    1.5.1

.AUTHOR
    Mark Biesma

.LINK
    https://github.com/MBiesma/WindowsUpdates.ps1

.DATE
    2026-12-02
#>

#requires -Version 5.1
#requires -RunAsAdministrator

[CmdletBinding()]
param(
    [string]$LogDirectory = 'C:\PSWindowsUpdate',

    [ValidateRange(1, 24)]
    [int]$UpdateTimeoutHours = 8
)

$scriptVersion = '1.5.1'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$transcriptStarted = $false
$exitCode = 0
$workerProcess = $null
$workerScript = $null

function Write-Log {
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('INFO', 'WARNING', 'ERROR')]
        [string]$Level = 'INFO'
    )

    Write-Host "[$(Get-Date -Format 'HH:mm:ss')] [$Level] $Message"
}

try {
    New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $logFile = Join-Path $LogDirectory "$timestamp-WindowsUpdate.log"
    $workerLog = Join-Path $LogDirectory "$timestamp-WindowsUpdate-Worker.log"
    $workerErrorLog = Join-Path $LogDirectory "$timestamp-WindowsUpdate-Worker-Error.log"
    $workerScript = Join-Path $env:TEMP "WindowsUpdate-Worker-$timestamp.ps1"

    New-Item -Path $logFile -ItemType File -Force | Out-Null
    Start-Transcript -LiteralPath $logFile -Append -Force | Out-Null
    $transcriptStarted = $true

    Write-Log "Windows Update Automation Script version: $scriptVersion"
    Write-Log "Running as: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
    Write-Log "PowerShell version: $($PSVersionTable.PSVersion)"
    Write-Log "Update worker timeout: $UpdateTimeoutHours hour(s)"

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    Write-Log 'Ensuring the NuGet package provider is installed for all users...'
    $nuGetProvider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if (-not $nuGetProvider) {
        Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' `
            -Scope AllUsers -Force -Confirm:$false -ErrorAction Stop | Out-Null

        $nuGetProvider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction Stop |
            Sort-Object Version -Descending |
            Select-Object -First 1
    }

    Write-Log "NuGet provider available: version $($nuGetProvider.Version)"

    Write-Log 'Checking the PowerShell Gallery repository...'
    $gallery = Get-PSRepository -Name PSGallery -ErrorAction SilentlyContinue
    if (-not $gallery) {
        Register-PSRepository -Default -ErrorAction Stop
        $gallery = Get-PSRepository -Name PSGallery -ErrorAction Stop
    }
    if ($gallery.InstallationPolicy -ne 'Trusted') {
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction Stop
    }

    Write-Log 'Ensuring PSWindowsUpdate is installed machine-wide...'
    $machineModule = Get-Module -Name PSWindowsUpdate -ListAvailable |
        Where-Object { $_.ModuleBase -like "$env:ProgramFiles\WindowsPowerShell\Modules\*" } |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if (-not $machineModule) {
        Install-Module -Name PSWindowsUpdate -Repository PSGallery -Scope AllUsers `
            -Force -AllowClobber -Confirm:$false -ErrorAction Stop

        $machineModule = Get-Module -Name PSWindowsUpdate -ListAvailable |
            Where-Object { $_.ModuleBase -like "$env:ProgramFiles\WindowsPowerShell\Modules\*" } |
            Sort-Object Version -Descending |
            Select-Object -First 1
    }

    if (-not $machineModule) {
        throw "PSWindowsUpdate is not available in $env:ProgramFiles\WindowsPowerShell\Modules."
    }

    Write-Log "PSWindowsUpdate found: version $($machineModule.Version) at $($machineModule.ModuleBase)"

    $workerContent = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

try {
    Import-Module PSWindowsUpdate -Force -ErrorAction Stop

    if (-not (Get-Command Install-WindowsUpdate -Module PSWindowsUpdate -ErrorAction SilentlyContinue)) {
        throw 'Install-WindowsUpdate is unavailable after importing PSWindowsUpdate.'
    }

    $availableUpdates = @(Get-WindowsUpdate -MicrosoftUpdate -ErrorAction Stop)

    if ($availableUpdates.Count -eq 0) {
        Write-Output 'No applicable Windows or Microsoft updates were found.'
        exit 0
    }

    Write-Output ("{0} applicable update(s) found. Starting installation." -f $availableUpdates.Count)

    Install-WindowsUpdate -MicrosoftUpdate -AcceptAll -Install -IgnoreReboot `
        -Confirm:$false -Verbose -ErrorAction Stop

    exit 0
}
catch {
    Write-Error ($_ | Out-String)
    exit 1
}
'@

    Set-Content -LiteralPath $workerScript -Value $workerContent -Encoding UTF8 -Force

    Write-Log 'Starting the isolated Windows Update worker process...'
    Write-Log "Worker output: $workerLog"

    $workerProcess = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -ArgumentList @('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $workerScript) `
        -RedirectStandardOutput $workerLog `
        -RedirectStandardError $workerErrorLog `
        -WindowStyle Hidden `
        -PassThru

    Write-Log "Worker process started with PID $($workerProcess.Id)."

    $timeoutMilliseconds = [int64]$UpdateTimeoutHours * 60 * 60 * 1000
    $completed = $workerProcess.WaitForExit($timeoutMilliseconds)

    if (-not $completed) {
        Write-Log "Worker exceeded the $UpdateTimeoutHours-hour timeout. Terminating its process tree." -Level ERROR
        & taskkill.exe /PID $workerProcess.Id /T /F | Out-Null
        throw "Windows Update worker timed out after $UpdateTimeoutHours hour(s)."
    }

    $workerProcess.Refresh()
    if ($workerProcess.ExitCode -ne 0) {
        $workerError = if (Test-Path $workerErrorLog) {
            (Get-Content -LiteralPath $workerErrorLog -Raw -ErrorAction SilentlyContinue).Trim()
        }
        else {
            'No worker error log was produced.'
        }
        throw "Windows Update worker exited with code $($workerProcess.ExitCode). $workerError"
    }

    Write-Log 'Windows Update worker completed successfully.'

    Import-Module $machineModule.Path -Force -ErrorAction Stop
    Write-Log 'Checking whether Windows has a pending reboot...'
    $rebootRequired = Get-WURebootStatus -Silent -ErrorAction Stop

    if ($rebootRequired) {
        $rebootDelaySeconds = 60
        $rebootScheduledFor = (Get-Date).AddSeconds($rebootDelaySeconds)
        $rebootMessage = "Windows Update Automation Script $scriptVersion completed."

        Write-Log 'Pending reboot status: YES.' -Level WARNING
        Write-Log ("A reboot will be scheduled for {0} ({1} seconds from now)." -f `
            $rebootScheduledFor.ToString('yyyy-MM-dd HH:mm:ss'), $rebootDelaySeconds) -Level WARNING

        & shutdown.exe /r /t $rebootDelaySeconds /d p:2:17 /c $rebootMessage
        $shutdownExitCode = $LASTEXITCODE

        if ($shutdownExitCode -ne 0) {
            Write-Log "Reboot scheduling failed. shutdown.exe exit code: $shutdownExitCode." -Level ERROR
            throw "shutdown.exe returned exit code $shutdownExitCode."
        }

        Write-Log ("Reboot scheduled successfully for {0}." -f `
            $rebootScheduledFor.ToString('yyyy-MM-dd HH:mm:ss')) -Level WARNING
    }
    else {
        Write-Log 'Pending reboot status: NO.'
        Write-Log 'No reboot has been scheduled.'
    }
}
catch {
    $exitCode = 1
    Write-Log $_.Exception.Message -Level ERROR
    Write-Host ($_ | Out-String)
}
finally {
    if ($workerProcess -and -not $workerProcess.HasExited) {
        & taskkill.exe /PID $workerProcess.Id /T /F | Out-Null
    }

    if ($workerScript -and (Test-Path -LiteralPath $workerScript)) {
        Remove-Item -LiteralPath $workerScript -Force -ErrorAction SilentlyContinue
    }

    if ($transcriptStarted) {
        try {
            Stop-Transcript | Out-Null
        }
        catch {
        }
    }
}

[Environment]::Exit($exitCode)
