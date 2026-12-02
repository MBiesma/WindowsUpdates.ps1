<#
.SYNOPSIS
    Windows Update Automation Script using PSWindowsUpdate

.DESCRIPTION
    Searches for available Microsoft and Windows updates, installs updates only
    when applicable updates are found, writes one timestamped transcript log,
    checks for a pending reboot, and schedules a reboot when required.

.VERSION
    1.5.2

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

    [ValidateRange(0, 3600)]
    [int]$RebootDelaySeconds = 60
)

$scriptVersion = '1.5.2'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$transcriptStarted = $false
$exitCode = 0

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
    $logFile = Join-Path -Path $LogDirectory -ChildPath "$timestamp-WindowsUpdate.log"
    New-Item -Path $logFile -ItemType File -Force | Out-Null

    Start-Transcript -LiteralPath $logFile -Append -Force | Out-Null
    $transcriptStarted = $true

    Write-Log "Windows Update Automation Script version: $scriptVersion"
    Write-Log "Transcript started: $logFile"
    Write-Log "Running as: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
    Write-Log "PowerShell version: $($PSVersionTable.PSVersion)"

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    Write-Log 'Ensuring the NuGet package provider is installed for all users...'
    $nuGetProvider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if (-not $nuGetProvider) {
        Install-PackageProvider `
            -Name NuGet `
            -MinimumVersion '2.8.5.201' `
            -Scope AllUsers `
            -Force `
            -Confirm:$false `
            -ErrorAction Stop | Out-Null

        $nuGetProvider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction Stop |
            Sort-Object Version -Descending |
            Select-Object -First 1
    }

    if (-not $nuGetProvider) {
        throw 'NuGet installation completed without error, but the provider cannot be found.'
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
        Install-Module `
            -Name PSWindowsUpdate `
            -Repository PSGallery `
            -Scope AllUsers `
            -Force `
            -AllowClobber `
            -Confirm:$false `
            -ErrorAction Stop

        $machineModule = Get-Module -Name PSWindowsUpdate -ListAvailable |
            Where-Object { $_.ModuleBase -like "$env:ProgramFiles\WindowsPowerShell\Modules\*" } |
            Sort-Object Version -Descending |
            Select-Object -First 1
    }

    if (-not $machineModule) {
        throw "PSWindowsUpdate is not available in $env:ProgramFiles\WindowsPowerShell\Modules."
    }

    Write-Log "PSWindowsUpdate found: version $($machineModule.Version) at $($machineModule.ModuleBase)"
    Import-Module $machineModule.Path -Force -ErrorAction Stop

    foreach ($requiredCommand in 'Get-WindowsUpdate', 'Install-WindowsUpdate', 'Get-WURebootStatus') {
        if (-not (Get-Command -Name $requiredCommand -Module PSWindowsUpdate -ErrorAction SilentlyContinue)) {
            throw "Required PSWindowsUpdate command '$requiredCommand' is unavailable."
        }
    }

    Write-Log 'Searching for applicable Windows and Microsoft updates...'
    $availableUpdates = @(Get-WindowsUpdate -MicrosoftUpdate -ErrorAction Stop)

    if ($availableUpdates.Count -eq 0) {
        Write-Log 'No applicable Windows or Microsoft updates were found.'
    }
    else {
        Write-Log ("{0} applicable update(s) found." -f $availableUpdates.Count)

        foreach ($update in $availableUpdates) {
            $updateTitle = if ($update.Title) { $update.Title } else { 'Title unavailable' }
            $updateKb = if ($update.KB) { $update.KB } else { 'KB unavailable' }
            Write-Log ("Available update: {0} - {1}" -f $updateKb, $updateTitle)
        }

        Write-Log 'Starting Windows Update installation...'
        Install-WindowsUpdate `
            -MicrosoftUpdate `
            -AcceptAll `
            -Install `
            -IgnoreReboot `
            -Confirm:$false `
            -Verbose `
            -ErrorAction Stop

        Write-Log 'Windows Update installation completed.'
    }

    Write-Log 'Checking whether Windows has a pending reboot...'
    $rebootRequired = Get-WURebootStatus -Silent -ErrorAction Stop

    if ($rebootRequired) {
        $rebootScheduledFor = (Get-Date).AddSeconds($RebootDelaySeconds)
        $rebootMessage = "Windows Update Automation Script $scriptVersion completed."

        Write-Log 'Pending reboot status: YES.' -Level WARNING
        Write-Log ("A reboot will be scheduled for {0} ({1} seconds from now)." -f `
            $rebootScheduledFor.ToString('yyyy-MM-dd HH:mm:ss'), $RebootDelaySeconds) -Level WARNING

        & shutdown.exe /r /t $RebootDelaySeconds /d p:2:17 /c $rebootMessage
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

    Write-Log 'Windows Update automation completed successfully.'
}
catch {
    $exitCode = 1
    Write-Log $_.Exception.Message -Level ERROR
    Write-Host ($_ | Out-String)
}
finally {
    if ($transcriptStarted) {
        try {
            Stop-Transcript | Out-Null
        }
        catch {
            # Preserve the original script result if transcript shutdown fails.
        }
    }
}

exit $exitCode
