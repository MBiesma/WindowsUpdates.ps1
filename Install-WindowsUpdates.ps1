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
$scriptPath = Join-Path $InstallDirectory 'WindowsUpdates.ps1'
$downloadPath = "$scriptPath.download"

try {
    Write-Host '[1/4] Creating installation directory...'
    New-Item -Path $InstallDirectory -ItemType Directory -Force | Out-Null

    Write-Host '[2/4] Downloading WindowsUpdates.ps1...'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $ScriptUrl -OutFile $downloadPath -UseBasicParsing

    if (-not (Test-Path -LiteralPath $downloadPath)) {
        throw 'The downloaded script was not found.'
    }
    if ((Get-Item -LiteralPath $downloadPath).Length -eq 0) {
        throw 'The downloaded script is empty.'
    }

    $firstBytes = [System.IO.File]::ReadAllBytes($downloadPath) | Select-Object -First 200
    $preview = [System.Text.Encoding]::UTF8.GetString([byte[]]$firstBytes)
    if ($preview -match '(?i)<!DOCTYPE|<html') {
        throw 'The download contains HTML instead of a PowerShell script.'
    }

    Move-Item -LiteralPath $downloadPath -Destination $scriptPath -Force
    Unblock-File -LiteralPath $scriptPath -ErrorAction SilentlyContinue

    Write-Host "[3/4] Creating scheduled task '$TaskName'..."

    # Use the native Task Scheduler COM API. This avoids schtasks.exe quoting
    # issues and XML schema differences between Windows Server versions.
    $service = New-Object -ComObject 'Schedule.Service'
    $service.Connect()
    $rootFolder = $service.GetFolder('\')
    $taskDefinition = $service.NewTask(0)

    $taskDefinition.RegistrationInfo.Description = "Installs Windows Updates on the last Sunday of every month at $RunAt."
    $taskDefinition.RegistrationInfo.Author = 'Windows Update Automation'

    # TASK_TRIGGER_MONTHLYDOW = 5
    $trigger = $taskDefinition.Triggers.Create(5)
    $trigger.Enabled = $true
    $trigger.DaysOfWeek = 1       # Sunday
    $trigger.WeeksOfMonth = 16    # Last week
    $trigger.MonthsOfYear = 4095  # January through December

    $hour, $minute = $RunAt.Split(':')
    $startDate = Get-Date -Hour ([int]$hour) -Minute ([int]$minute) -Second 0
    $trigger.StartBoundary = $startDate.ToString('yyyy-MM-ddTHH:mm:ss')

    # Run as Local SYSTEM with highest privileges.
    $taskDefinition.Principal.UserId = 'SYSTEM'
    $taskDefinition.Principal.LogonType = 5 # TASK_LOGON_SERVICE_ACCOUNT
    $taskDefinition.Principal.RunLevel = 1  # TASK_RUNLEVEL_HIGHEST

    $settings = $taskDefinition.Settings
    $settings.Enabled = $true
    $settings.StartWhenAvailable = $true
    $settings.AllowDemandStart = $true
    $settings.DisallowStartIfOnBatteries = $false
    $settings.StopIfGoingOnBatteries = $false
    $settings.RunOnlyIfNetworkAvailable = $true
    $settings.MultipleInstances = 2 # Ignore a new start if already running
    $settings.ExecutionTimeLimit = 'PT8H'

    # TASK_ACTION_EXEC = 0
    $action = $taskDefinition.Actions.Create(0)
    $action.Path = 'powershell.exe'
    $action.Arguments = '-ExecutionPolicy Bypass -NoProfile -NonInteractive -WindowStyle Hidden -File "{0}"' -f $scriptPath
    $action.WorkingDirectory = $InstallDirectory

    # TASK_CREATE_OR_UPDATE = 6, TASK_LOGON_SERVICE_ACCOUNT = 5
    $null = $rootFolder.RegisterTaskDefinition(
        $TaskName,
        $taskDefinition,
        6,
        'SYSTEM',
        $null,
        5,
        $null
    )

    Write-Host '[4/4] Verifying installation...'
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    $taskInfo = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction Stop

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
        Write-Warning 'The Windows Update task will now start. The system may reboot automatically.'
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
