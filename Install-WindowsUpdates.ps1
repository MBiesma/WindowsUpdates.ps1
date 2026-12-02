#requires -Version 5.1
#requires -RunAsAdministrator

[CmdletBinding()]
param(
    [string]$InstallDirectory = 'C:\PSWindowsUpdate',
    [string]$TaskName = 'Windows Updates',

    [ValidatePattern('^([01]\d|2[0-3]):[0-5]\d$')]
    [string]$RunAt = '04:00',

    [string]$ScriptUrl = 'https://raw.githubusercontent.com/MBiesma/WindowsUpdates.ps1/refs/heads/main/WindowsUpdates.ps1',

    [switch]$RunNow
)

$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path -Path $InstallDirectory -ChildPath 'WindowsUpdates.ps1'
$downloadPath = "$scriptPath.download"

try {
    Write-Host '[1/4] Creating installation directory...'
    New-Item -Path $InstallDirectory -ItemType Directory -Force | Out-Null

    Write-Host '[2/4] Downloading WindowsUpdates.ps1...'

    # GitHub and PowerShell Gallery require modern TLS.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    Invoke-WebRequest `
        -Uri $ScriptUrl `
        -OutFile $downloadPath `
        -UseBasicParsing

    if (-not (Test-Path -LiteralPath $downloadPath)) {
        throw 'The downloaded script was not found.'
    }

    if ((Get-Item -LiteralPath $downloadPath).Length -eq 0) {
        throw 'The downloaded script is empty.'
    }

    # Prevent an HTML error page from being installed as a PowerShell script.
    $firstBytes = [System.IO.File]::ReadAllBytes($downloadPath) | Select-Object -First 200
    $preview = [System.Text.Encoding]::UTF8.GetString([byte[]]$firstBytes)

    if ($preview -match '(?i)<!DOCTYPE|<html') {
        throw 'The download contains HTML instead of a PowerShell script.'
    }

    Move-Item `
        -LiteralPath $downloadPath `
        -Destination $scriptPath `
        -Force

    Unblock-File -LiteralPath $scriptPath -ErrorAction SilentlyContinue

    Write-Host "[3/4] Creating scheduled task '$TaskName'..."

    $taskCommand = 'powershell.exe -ExecutionPolicy Bypass -NoProfile -NonInteractive -WindowStyle Hidden -File "{0}"' -f $scriptPath

    # schtasks supports the LAST SUN monthly schedule directly.
    $schtasksArguments = @(
        '/Create'
        '/TN', $TaskName
        '/SC', 'MONTHLY'
        '/MO', 'LAST'
        '/D', 'SUN'
        '/ST', $RunAt
        '/RU', 'SYSTEM'
        '/RL', 'HIGHEST'
        '/TR', $taskCommand
        '/F'
    )

    # Invoke schtasks directly. This preserves arguments containing spaces,
    # such as the task name "Windows Updates" and the PowerShell action.
    & "$env:SystemRoot\System32\schtasks.exe" @schtasksArguments
    $schtasksExitCode = $LASTEXITCODE

    if ($schtasksExitCode -ne 0) {
        throw "schtasks.exe returned exit code $schtasksExitCode."
    }

    Write-Host '[4/4] Verifying installation...'

    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    $taskInfo = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction Stop

    if (-not (Test-Path -LiteralPath $scriptPath)) {
        throw "The update script was not found at $scriptPath."
    }

    Write-Host ''
    Write-Host 'Installation completed successfully.' -ForegroundColor Green
    Write-Host "Script        : $scriptPath"
    Write-Host "Scheduled task: $($task.TaskName)"
    Write-Host "Schedule      : Last Sunday of every month at $RunAt"
    Write-Host 'Run as        : SYSTEM'
    Write-Host 'Privileges    : Highest'
    Write-Host "Next run      : $($taskInfo.NextRunTime)"

    if ($RunNow) {
        Write-Host ''
        Write-Warning 'The Windows Update task will now be started. The system may reboot automatically.'
        Start-ScheduledTask -TaskName $TaskName
        Write-Host 'The scheduled task has been started.' -ForegroundColor Green
    }
}
catch {
    if (Test-Path -LiteralPath $downloadPath) {
        Remove-Item -LiteralPath $downloadPath -Force -ErrorAction SilentlyContinue
    }

    Write-Error "Installation failed: $($_.Exception.Message)"
    exit 1
}
