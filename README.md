# Windows Update Automation Script

[![PowerShell](https://img.shields.io/badge/PowerShell-v5%2B-blue.svg)](https://docs.microsoft.com/en-us/powershell/)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

## Overview

This PowerShell solution automates the installation of available Windows updates using the widely used **PSWindowsUpdate** module. It downloads and installs updates, records the complete update process in timestamped log files, and automatically restarts the system when Windows Update requires a reboot.

The solution is intended for system administrators and IT professionals who want to manage Windows updates in a consistent and unattended manner without using the Windows Update graphical interface.

The included installer can deploy the update script and create a Windows Scheduled Task automatically. By default, the scheduled task runs on the **last Sunday of every month at 04:00 AM**.

---

## Features

- Automatically installs all available Windows updates.
- Creates detailed, timestamped transcript logs.
- Automatically restarts the system when an update requires a reboot.
- Enforces TLS 1.2 for secure communication with the PowerShell Gallery.
- Checks for and installs the required NuGet package provider.
- Checks for and installs the **PSWindowsUpdate** module.
- Supports unattended execution with `ExecutionPolicy Bypass`.
- Includes an installation script for automated deployment.
- Creates a Windows Scheduled Task that runs as `SYSTEM` with the highest privileges.
- Runs automatically on the last Sunday of every month at 04:00 AM.

---

## How It Works

### 1. Automated installation

`Install-WindowsUpdates.ps1` performs the following actions:

1. Creates the directory `C:\PSWindowsUpdate` if it does not already exist.
2. Downloads the latest version of `WindowsUpdates.ps1` from this repository.
3. Saves the update script as:

   ```text
   C:\PSWindowsUpdate\WindowsUpdates.ps1
   ```

4. Creates a Windows Scheduled Task named `Windows Updates`.
5. Configures the task to run as `SYSTEM` with the highest privileges.
6. Configures the task to run on the last Sunday of every month at 04:00 AM.
7. Replaces an existing scheduled task with the same name when necessary.

### 2. Execution Policy Bypass

The update script uses `ExecutionPolicy Bypass` so it can run unattended without permanently changing the system-wide PowerShell execution policy.

### 3. Logging

The script creates the logging directory if it does not exist:

```text
C:\PSWindowsUpdate
```

Each execution generates a timestamped transcript log for troubleshooting and auditing.

### 4. Dependency checks

The script:

- Verifies that the NuGet package provider is installed and installs it when required.
- Verifies that the **PSWindowsUpdate** module is installed and installs it from the PowerShell Gallery when required.
- Imports the module before starting the update process.

### 5. Windows Update installation

All available Windows updates are installed silently. Required confirmations are accepted automatically.

### 6. Automatic reboot

If one or more updates require a restart, the system is rebooted automatically.

### 7. Error handling

Errors are captured and written to the transcript log to simplify troubleshooting.

---

## Prerequisites

- Windows PowerShell 5.0 or later.
- A supported Windows client or Windows Server operating system.
- Internet access to GitHub, the PowerShell Gallery, and Microsoft Windows Update services.
- Local administrator privileges.
- Permission to install PowerShell modules, Windows updates, and restart the system.

> [!IMPORTANT]
> Run the installation command from **Windows PowerShell as Administrator**. The update process can restart the server automatically when required by installed updates.

---

## Automated Installation

Open **Windows PowerShell as Administrator** and run the following command:

```powershell
$u='https://raw.githubusercontent.com/MBiesma/WindowsUpdates.ps1/refs/heads/main/Install-WindowsUpdates.ps1'; $f=Join-Path $env:TEMP 'Install-WindowsUpdates.ps1'; Invoke-WebRequest -Uri $u -OutFile $f -UseBasicParsing; powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f
```

This command:

1. Downloads `Install-WindowsUpdates.ps1` to the current user's temporary directory.
2. Starts a new Windows PowerShell process with `ExecutionPolicy Bypass`.
3. Installs the update script in `C:\PSWindowsUpdate`.
4. Creates the scheduled task.

After installation, the scheduled task runs automatically on the **last Sunday of every month at 04:00 AM**.

---

## Install and Run Immediately

To install the scheduled task and start it immediately for testing, use:

```powershell
$u='https://raw.githubusercontent.com/MBiesma/WindowsUpdates.ps1/refs/heads/main/Install-WindowsUpdates.ps1'; $f=Join-Path $env:TEMP 'Install-WindowsUpdates.ps1'; Invoke-WebRequest -Uri $u -OutFile $f -UseBasicParsing; powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f -RunNow
```

> [!WARNING]
> The `-RunNow` parameter starts the Windows Update task immediately. Available updates may be installed and the system may restart automatically without further confirmation.

---

## Manual Installation

Alternatively, download or clone this repository and run the installer from an elevated Windows PowerShell session:

```powershell
.\Install-WindowsUpdates.ps1
```

To install and immediately start the scheduled task:

```powershell
.\Install-WindowsUpdates.ps1 -RunNow
```

---

## Manual Update Execution

To run the Windows Update script directly without waiting for the scheduled task, open Windows PowerShell as Administrator and run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\PSWindowsUpdate\WindowsUpdates.ps1"
```

If the repository was downloaded manually and the script has not been installed yet, run it from the repository directory:

```powershell
.\WindowsUpdates.ps1
```

---

## Scheduled Task Configuration

The installer creates the following scheduled task:

| Setting | Value |
|---|---|
| Task name | `Windows Updates` |
| Schedule | Monthly |
| Day | Last Sunday of the month |
| Start time | 04:00 AM |
| User account | `SYSTEM` |
| Privileges | Highest privileges |
| Program | `powershell.exe` |
| Script | `C:\PSWindowsUpdate\WindowsUpdates.ps1` |

The task executes the following command:

```text
powershell.exe -ExecutionPolicy Bypass -NoProfile -NonInteractive -WindowStyle Hidden -File "C:\PSWindowsUpdate\WindowsUpdates.ps1"
```

---

## Verification

### Verify the scheduled task

```powershell
Get-ScheduledTask -TaskName 'Windows Updates'
```

### View detailed task information

```powershell
Get-ScheduledTask -TaskName 'Windows Updates' | Format-List *
```

### Check the next scheduled run

```powershell
Get-ScheduledTaskInfo -TaskName 'Windows Updates'
```

### Start the task manually

```powershell
Start-ScheduledTask -TaskName 'Windows Updates'
```

### Review the task result

```powershell
Get-ScheduledTaskInfo -TaskName 'Windows Updates' | Select-Object LastRunTime, LastTaskResult, NextRunTime
```

A `LastTaskResult` value of `0` generally indicates that the scheduled task completed successfully. Always review the transcript log as well to confirm the Windows Update result.

---

## Log Files

Logs are stored in:

```text
C:\PSWindowsUpdate
```

Review the most recent transcript log after a scheduled or manual execution to verify installed updates, warnings, errors, and reboot activity.

---

## Updating the Installed Script

Running the automated installation command again downloads the latest version of `WindowsUpdates.ps1` and replaces the existing scheduled task configuration.

```powershell
$u='https://raw.githubusercontent.com/MBiesma/WindowsUpdates.ps1/refs/heads/main/Install-WindowsUpdates.ps1'; $f=Join-Path $env:TEMP 'Install-WindowsUpdates.ps1'; Invoke-WebRequest -Uri $u -OutFile $f -UseBasicParsing; powershell.exe -NoProfile -ExecutionPolicy Bypass -File $f
```

---

## Uninstallation

To remove the scheduled task:

```powershell
Unregister-ScheduledTask -TaskName 'Windows Updates' -Confirm:$false
```

To also remove the installed script and log directory:

```powershell
Remove-Item -Path 'C:\PSWindowsUpdate' -Recurse -Force
```

> [!WARNING]
> Removing `C:\PSWindowsUpdate` also deletes all transcript log files stored in that directory.

---

## Troubleshooting

### The installation command must be run as Administrator

Start Windows PowerShell by selecting **Run as administrator**, then execute the installation command again.

### GitHub cannot be reached

Verify that the server can access:

```text
https://raw.githubusercontent.com
```

A proxy server, firewall rule, TLS inspection policy, or restricted outbound internet connection may block the download.

### PSWindowsUpdate cannot be installed

Verify connectivity to the PowerShell Gallery and confirm that TLS 1.2 traffic is allowed. Also check whether an internal repository policy or PowerShell repository configuration prevents module installation.

### The task exists but does not run

Check the scheduled task status and recent result:

```powershell
Get-ScheduledTask -TaskName 'Windows Updates'
Get-ScheduledTaskInfo -TaskName 'Windows Updates'
```

Also review the **Task Scheduler Operational** event log and the transcript logs in `C:\PSWindowsUpdate`.

### The server restarted unexpectedly

This solution is designed to reboot automatically when installed updates require a restart. Use it only during an approved maintenance window.

---

## Security Considerations

The installation oneliner downloads and executes a PowerShell script from the `main` branch of this repository. Before using it in a production environment:

- Review `Install-WindowsUpdates.ps1` and `WindowsUpdates.ps1`.
- Restrict write access to the GitHub repository.
- Consider referencing a versioned release or commit-specific URL for controlled production deployments.
- Test the solution on a non-production system first.
- Run updates only during an approved maintenance window.

---

## License

This project is licensed under the MIT License. See the [LICENSE](LICENSE) file for details.
