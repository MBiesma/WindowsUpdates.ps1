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

    $hour, $minute = $RunAt.Split(':')
    $startBoundary = '{0:yyyy-MM-dd}T{1}:{2}:00' -f (Get-Date), $hour, $minute
    $escapedScriptPath = [Security.SecurityElement]::Escape($scriptPath)

    # Task Scheduler XML is used because it supports the last Sunday of each month
    # without the command-line quoting issues of schtasks.exe.
    $taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Installs Windows Updates on the last Sunday of every month at $RunAt.</Description>
  </RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>$startBoundary</StartBoundary>
      <Enabled>true</Enabled>
      <ScheduleByMonthDayOfWeek>
        <Weeks>
          <Week>Last</Week>
        </Weeks>
        <DaysOfWeek>
          <Sunday />
        </DaysOfWeek>
        <Months>
          <January /><February /><March /><April /><May /><June />
          <July /><August /><September /><October /><November /><December />
        </Months>
      </ScheduleByMonthDayOfWeek>
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <LogonType>ServiceAccount</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>true</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT8H</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-ExecutionPolicy Bypass -NoProfile -NonInteractive -WindowStyle Hidden -File &quot;$escapedScriptPath&quot;</Arguments>
    </Exec>
  </Actions>
</Task>
"@

    Register-ScheduledTask -TaskName $TaskName -Xml $taskXml -Force | Out-Null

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
