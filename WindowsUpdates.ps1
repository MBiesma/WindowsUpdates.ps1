<#
.SYNOPSIS
    Windows Update Automation Script using PSWindowsUpdate

.DESCRIPTION
    Searches for available Microsoft and Windows updates, installs updates only
    when applicable updates are found, writes one timestamped log file,
    checks for a pending reboot, and schedules a reboot when required.

    Logging is done by the script itself: every Write-Log line is appended
    directly to the log file, and the output of the PSWindowsUpdate cmdlets
    (verbose, warning, error and result output) is captured and written to the
    same log file. Start-Transcript is intentionally not used, because in
    Windows PowerShell 5.1 the PSWindowsUpdate cmdlets end the running
    transcript, which caused everything after the update search to be missing
    from the log file.

.VERSION
    1.6.0

.AUTHOR
    Mark Biesma

.LINK
    https://github.com/MBiesma/WindowsUpdates.ps1

.DATE
    2026-12-02

.NOTES
    1.6.0  Replaced Start-Transcript by direct file logging so the complete run
           is logged. Output of PSWindowsUpdate, Install-Module,
           Install-PackageProvider and shutdown.exe is now captured in the log.
           Errors now include position and stack trace in the log.
    1.5.2  Previous version (transcript based logging).
#>

#requires -Version 5.1
#requires -RunAsAdministrator

[CmdletBinding()]
param(
    [string]$LogDirectory = 'C:\PSWindowsUpdate',

    [ValidateRange(0, 3600)]
    [int]$RebootDelaySeconds = 60
)

$scriptVersion = '1.6.0'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script:LogFile = $null
$script:LogEncoding = New-Object System.Text.UTF8Encoding($true)
$exitCode = 0

function Write-Log {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Message,

        [ValidateSet('INFO', 'WARNING', 'ERROR', 'VERBOSE')]
        [string]$Level = 'INFO'
    )

    foreach ($line in ($Message -split '\r?\n')) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        # Console / ISE output
        Write-Host "[$(Get-Date -Format 'HH:mm:ss')] [$Level] $line"

        # Log file output (written directly, independent of any transcript)
        if ($script:LogFile) {
            try {
                $fileLine = '[{0}] [{1}] {2}{3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $line, [Environment]::NewLine
                [System.IO.File]::AppendAllText($script:LogFile, $fileLine, $script:LogEncoding)
            }
            catch {
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] [WARNING] Could not write to log file: $($_.Exception.Message)"
            }
        }
    }
}

function Invoke-LoggedCommand {
    <#
    Runs a script block, writes all streams (verbose, warning, error, debug,
    information/Write-Host) to the console and the log file, and returns only
    the regular output objects of the script block.
    #>
    param(
        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock
    )

    $capturedOutput = [System.Collections.Generic.List[object]]::new()

    & $ScriptBlock *>&1 | ForEach-Object {
        $record = $_

        if ($record -is [System.Management.Automation.ErrorRecord]) {
            Write-Log (($record | Out-String).Trim()) -Level ERROR
        }
        elseif ($record -is [System.Management.Automation.WarningRecord]) {
            Write-Log $record.Message -Level WARNING
        }
        elseif ($record -is [System.Management.Automation.VerboseRecord]) {
            Write-Log $record.Message -Level VERBOSE
        }
        elseif ($record -is [System.Management.Automation.DebugRecord]) {
            Write-Log $record.Message -Level VERBOSE
        }
        elseif ($record -is [System.Management.Automation.InformationRecord]) {
            Write-Log ([string]$record.MessageData)
        }
        else {
            $capturedOutput.Add($record)
        }
    }

    return $capturedOutput.ToArray()
}

try {
    New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null

    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $logFile = Join-Path -Path $LogDirectory -ChildPath "$timestamp-WindowsUpdate.log"
    New-Item -Path $logFile -ItemType File -Force | Out-Null
    $script:LogFile = $logFile

    Write-Log "Windows Update Automation Script version: $scriptVersion"
    Write-Log "Log file: $logFile"
    Write-Log "Computer: $env:COMPUTERNAME"
    Write-Log "Running as: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
    Write-Log "PowerShell version: $($PSVersionTable.PSVersion)"
    Write-Log "Host application: $($Host.Name)"

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    Write-Log 'Ensuring the NuGet package provider is installed for all users...'
    $nuGetProvider = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if (-not $nuGetProvider) {
        Invoke-LoggedCommand {
            Install-PackageProvider `
                -Name NuGet `
                -MinimumVersion '2.8.5.201' `
                -Scope AllUsers `
                -Force `
                -Confirm:$false `
                -ErrorAction Stop | Out-Null
        } | Out-Null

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
        Write-Log 'Setting the PSGallery installation policy to Trusted...'
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction Stop
    }

    Write-Log 'Ensuring PSWindowsUpdate is installed machine-wide...'
    $machineModule = Get-Module -Name PSWindowsUpdate -ListAvailable |
        Where-Object { $_.ModuleBase -like "$env:ProgramFiles\WindowsPowerShell\Modules\*" } |
        Sort-Object Version -Descending |
        Select-Object -First 1

    if (-not $machineModule) {
        Write-Log 'PSWindowsUpdate not found machine-wide. Installing from PSGallery...'
        Invoke-LoggedCommand {
            Install-Module `
                -Name PSWindowsUpdate `
                -Repository PSGallery `
                -Scope AllUsers `
                -Force `
                -AllowClobber `
                -Confirm:$false `
                -ErrorAction Stop
        } | Out-Null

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
    $availableUpdates = @(Invoke-LoggedCommand { Get-WindowsUpdate -MicrosoftUpdate -ErrorAction Stop })

    if ($availableUpdates.Count -eq 0) {
        Write-Log 'No applicable Windows or Microsoft updates were found.'
    }
    else {
        Write-Log ('{0} applicable update(s) found.' -f $availableUpdates.Count)

        foreach ($update in $availableUpdates) {
            $updateTitle = if ($update.Title) { $update.Title } else { 'Title unavailable' }
            $updateKb = if ($update.KB) { $update.KB } else { 'KB unavailable' }
            Write-Log ('Available update: {0} - {1}' -f $updateKb, $updateTitle)
        }

        Write-Log 'Starting Windows Update installation...'
        $installResults = @(Invoke-LoggedCommand {
            Install-WindowsUpdate `
                -MicrosoftUpdate `
                -AcceptAll `
                -Install `
                -IgnoreReboot `
                -Confirm:$false `
                -Verbose `
                -ErrorAction Stop
        })

        foreach ($installResult in $installResults) {
            Write-Log ('Install result: {0} | {1} | {2} | {3}' -f
                $installResult.Result, $installResult.KB, $installResult.Size, $installResult.Title)
        }

        Write-Log 'Windows Update installation completed.'
    }

    Write-Log 'Checking whether Windows has a pending reboot...'
    $rebootCheck = @(Invoke-LoggedCommand { Get-WURebootStatus -Silent -ErrorAction Stop })
    $rebootValues = @($rebootCheck | Where-Object { $_ -is [bool] })

    if ($rebootValues.Count -eq 0) {
        Write-Log 'Get-WURebootStatus did not return a True/False value; assuming no reboot is pending.' -Level WARNING
        $rebootRequired = $false
    }
    else {
        $rebootRequired = $rebootValues[-1]
    }

    if ($rebootRequired) {
        $rebootScheduledFor = (Get-Date).AddSeconds($RebootDelaySeconds)
        $rebootMessage = "Windows Update Automation Script $scriptVersion completed."

        Write-Log 'Pending reboot status: YES.' -Level WARNING
        Write-Log ('A reboot will be scheduled for {0} ({1} seconds from now).' -f
            $rebootScheduledFor.ToString('yyyy-MM-dd HH:mm:ss'), $RebootDelaySeconds) -Level WARNING

        # Native stderr output must not be turned into a terminating error here.
        $previousErrorAction = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $shutdownOutput = & shutdown.exe /r /t $RebootDelaySeconds /d p:2:17 /c $rebootMessage 2>&1
            $shutdownExitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorAction
        }

        foreach ($shutdownLine in $shutdownOutput) {
            Write-Log ([string]$shutdownLine)
        }

        if ($shutdownExitCode -ne 0) {
            Write-Log "Reboot scheduling failed. shutdown.exe exit code: $shutdownExitCode." -Level ERROR
            throw "shutdown.exe returned exit code $shutdownExitCode."
        }

        Write-Log ('Reboot scheduled successfully for {0}.' -f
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
    $errorRecord = $_

    Write-Log $errorRecord.Exception.Message -Level ERROR

    if ($errorRecord.InvocationInfo -and $errorRecord.InvocationInfo.PositionMessage) {
        Write-Log $errorRecord.InvocationInfo.PositionMessage -Level ERROR
    }

    if ($errorRecord.ScriptStackTrace) {
        Write-Log "Stack trace: $($errorRecord.ScriptStackTrace)" -Level ERROR
    }
}
finally {
    Write-Log ('Script finished with exit code {0}.' -f $exitCode)
}

exit $exitCode
