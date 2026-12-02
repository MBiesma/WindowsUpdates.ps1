<#
.SYNOPSIS
    Windows Update Automation Script using PSWindowsUpdate

.DESCRIPTION
    Automatically installs all available Windows updates, logs the complete
    process, and reboots the system automatically if an update requires it.

.VERSION
    1.4.6

.AUTHOR
    Mark Biesma

.LINK
    https://github.com/MBiesma/WindowsUpdates.ps1

.DATE
    2026-12-02

.NOTES
    Intended to run from Windows Task Scheduler as LOCAL SYSTEM with highest
    privileges. PSWindowsUpdate and NuGet are installed for AllUsers so they
    remain available to the SYSTEM account.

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

$scriptVersion = '1.4.6'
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

    # Pre-create the exact file so Start-Transcript cannot use a temporary/random name.
    New-Item -Path $logFile -ItemType File -Force | Out-Null
    Start-Transcript -LiteralPath $logFile -Append -Force | Out-Null
    $transcriptStarted = $true

    Write-Log "Windows Update Automation Script version: $scriptVersion"
    Write-Log "Transcript started: $logFile"
    Write-Log "Running as: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
    Write-Log "PowerShell version: $($PSVersionTable.PSVersion)"

    # Required by PowerShell Gallery on Windows PowerShell 5.1.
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

    Write-Log 'Ensuring the PSWindowsUpdate module is installed for all users...'
    $module = Get-Module -Name PSWindowsUpdate -ListAvailable |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if (-not $module) {
        Install-Module `
            -Name PSWindowsUpdate `
            -Repository PSGallery `
            -Scope AllUsers `
            -Force `
            -AllowClobber `
            -Confirm:$false `
            -ErrorAction Stop

        # Update the current process with the machine-wide module path.
        $machineModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine')
        $userModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'User')
        $env:PSModulePath = @($machineModulePath, $userModulePath) -join ';'

        $module = Get-Module -Name PSWindowsUpdate -ListAvailable |
            Sort-Object Version -Descending |
            Select-Object -First 1
    }

    if (-not $module) {
        throw 'PSWindowsUpdate installation completed without error, but the module cannot be found.'
    }

    Write-Log "PSWindowsUpdate found: version $($module.Version) at $($module.ModuleBase)"
    Import-Module $module.Path -Force -ErrorAction Stop

    $installCommand = Get-Command `
        -Name Install-WindowsUpdate `
        -Module PSWindowsUpdate `
        -ErrorAction SilentlyContinue

    if (-not $installCommand) {
        throw 'PSWindowsUpdate was imported, but Install-WindowsUpdate is unavailable.'
    }

    Write-Log 'Starting Windows Update discovery and installation...'
    Write-Log 'The server will reboot automatically if an installed update requires it.' -Level WARNING

    Install-WindowsUpdate `
        -MicrosoftUpdate `
        -AcceptAll `
        -Install `
        -AutoReboot `
        -Confirm:$false `
        -Verbose `
        -ErrorAction Stop

    Write-Log 'Windows Update processing completed successfully.'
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
            # Do not replace the original script result with a transcript error.
        }
    }
}

exit $exitCode
