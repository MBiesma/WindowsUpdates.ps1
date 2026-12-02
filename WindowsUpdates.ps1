<#
.SYNOPSIS
    Windows Update Automation Script using PSWindowsUpdate

.DESCRIPTION
    Automatically installs available Microsoft and Windows updates, logs the
    complete process, and reboots the system when an installed update requires it.

.VERSION
    1.4.8

.AUTHOR
    Mark Biesma

.LINK
    https://github.com/MBiesma/WindowsUpdates.ps1

.DATE
    2026-12-02

.NOTES
    Intended to run from Windows Task Scheduler as LOCAL SYSTEM with highest
    privileges. NuGet and PSWindowsUpdate are installed for AllUsers.

    Default script location:
        C:\PSWindowsUpdate\WindowsUpdates.ps1

    Default log location:
        C:\PSWindowsUpdate
#>

#requires -Version 5.1
#requires -RunAsAdministrator

[CmdletBinding()]
param(
    [string]$LogDirectory = 'C:\PSWindowsUpdate'
)

$scriptVersion = '1.4.8'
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

    $logFileName = '{0}-WindowsUpdate.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss')
    $logFile = Join-Path -Path $LogDirectory -ChildPath $logFileName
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
    $allModules = Get-Module -Name PSWindowsUpdate -ListAvailable |
        Sort-Object Version -Descending

    $machineModule = $allModules |
        Where-Object { $_.ModuleBase -like "$env:ProgramFiles\WindowsPowerShell\Modules\*" } |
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
        throw "PSWindowsUpdate is not available in $env:ProgramFiles\WindowsPowerShell\Modules after installation."
    }

    Write-Log "PSWindowsUpdate found: version $($machineModule.Version) at $($machineModule.ModuleBase)"
    Import-Module $machineModule.Path -Force -ErrorAction Stop

    $installCommand = Get-Command `
        -Name Install-WindowsUpdate `
        -Module PSWindowsUpdate `
        -ErrorAction SilentlyContinue

    if (-not $installCommand) {
        throw 'PSWindowsUpdate was imported, but Install-WindowsUpdate is unavailable.'
    }

    Write-Log 'Starting Windows Update discovery and installation...'
    Write-Log 'Updates are installed without allowing PSWindowsUpdate to control the reboot.'

    # Do not use -AutoReboot here. On some Windows Server 2019 systems the
    # PSWindowsUpdate reboot handling can leave powershell.exe alive after the
    # transcript has ended, causing Task Scheduler result 0x41301.
    Install-WindowsUpdate `
        -MicrosoftUpdate `
        -AcceptAll `
        -Install `
        -IgnoreReboot `
        -Confirm:$false `
        -Verbose `
        -ErrorAction Stop

    Write-Log 'Windows Update processing completed successfully.'

    $rebootRequired = Get-WURebootStatus -Silent -ErrorAction Stop
    if ($rebootRequired) {
        Write-Log 'A reboot is required. Windows will restart in 60 seconds.' -Level WARNING
        & shutdown.exe /r /t 60 /d p:2:17 /c "Windows Update Automation Script $scriptVersion completed."
        if ($LASTEXITCODE -ne 0) {
            throw "shutdown.exe returned exit code $LASTEXITCODE."
        }
    }
    else {
        Write-Log 'No reboot is required.'
    }
}
catch {
    $exitCode = 1
    Write-Log $_.Exception.Message -Level ERROR
    Write-Host ($_ | Out-String)
}
finally {
    # PSWindowsUpdate can leave PowerShell jobs or subscriptions behind.
    # Stop and remove only resources owned by this scheduled PowerShell process.
    Get-Job -ErrorAction SilentlyContinue |
        Stop-Job -ErrorAction SilentlyContinue

    Get-Job -ErrorAction SilentlyContinue |
        Remove-Job -Force -ErrorAction SilentlyContinue

    Get-EventSubscriber -ErrorAction SilentlyContinue |
        Unregister-Event -Force -ErrorAction SilentlyContinue

    if ($transcriptStarted) {
        try {
            Stop-Transcript | Out-Null
        }
        catch {
            # Preserve the original script result if transcript shutdown fails.
        }
    }
}

# Terminate the scheduled powershell.exe process explicitly. This prevents
# Task Scheduler from remaining in state 0x41301 after the script has finished.
[Environment]::Exit($exitCode)
