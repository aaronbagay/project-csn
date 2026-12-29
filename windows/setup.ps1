# setup.ps1: the last step of the unattended install.
#
# Windows runs this from the seed CD at the first login. It makes the VM
# reachable over SSH, and nothing more. Ansible does the rest from there.
#
# If it stops halfway, read C:\csn-setup.log in the VM.

$ErrorActionPreference = 'Stop' # stop at the first error
Start-Transcript -Path C:\csn-setup.log

# --- Network: a fixed address, as for the other lab VMs ---
# netsh replaces whatever DHCP may have set. 9.9.9.9 is Quad9, so OPNsense's
# internet switch controls this VM's DNS too.
$card = (Get-NetAdapter -Physical | Select-Object -First 1).Name
netsh interface ipv4 set address name="$card" static 10.10.20.10 255.255.255.0 10.10.20.1
if ($LASTEXITCODE -ne 0) { throw 'Could not set the address' }
netsh interface ipv4 set dnsservers name="$card" static 9.9.9.9 primary validate=no
if ($LASTEXITCODE -ne 0) { throw 'Could not set the DNS server' }

# --- SSH server ---
# Windows can also install its own copy, but only by downloading it. This is the
# same program from Microsoft's GitHub page. $PSScriptRoot is this CD.
$options = "/i `"$PSScriptRoot\openssh.msi`" /qn /norestart ADDLOCAL=Server"
$msi = Start-Process msiexec.exe -ArgumentList $options -Wait -PassThru
if ($msi.ExitCode -notin 0, 3010) { throw "The SSH installer failed: $($msi.ExitCode)" }

# The installer only opens port 22 on networks marked "private". Windows marks
# this one "public", because it can't identify it.
New-NetFirewallRule -Name csn-ssh -DisplayName 'CSN: SSH' -Direction Inbound `
    -Protocol TCP -LocalPort 22 -Action Allow -Profile Any | Out-Null

# Your lab key. For administrators, OpenSSH reads this one file, and ignores it
# if anyone but Administrators and SYSTEM can change it.
$keys = "$env:ProgramData\ssh\administrators_authorized_keys"
New-Item -ItemType Directory -Force -Path (Split-Path $keys) | Out-Null
Copy-Item "$PSScriptRoot\csn_ed25519.pub" $keys
Set-ItemProperty $keys -Name IsReadOnly -Value $false # files on a CD are read-only
icacls.exe $keys /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F'
if ($LASTEXITCODE -ne 0) { throw 'Could not protect the key file' }

Set-Service sshd -StartupType Automatic
Restart-Service sshd

# --- Tidy up ---
# Without hibernation, a shutdown is a real shutdown. Otherwise Windows saves part
# of itself to disk, and the next start continues from there.
powercfg.exe /hibernate off
if ($LASTEXITCODE -ne 0) { throw 'Could not turn off hibernation' }

# Otherwise the display turns off after 5 minutes, and the first `virsh shutdown`
# only wakes it.
powercfg.exe /change monitor-timeout-ac 0

# Setup leaves a copy of the answer file that every user can read, password and all.
Remove-Item C:\Windows\Panther\unattend-original.xml

# Stop logging in automatically, and remove the password stored for it.
$winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Set-ItemProperty $winlogon -Name AutoAdminLogon -Value '0'
Remove-ItemProperty $winlogon -Name DefaultPassword, AutoLogonCount -ErrorAction SilentlyContinue

# verify-win11-vm.sh looks for this file. It only exists if all of this worked.
New-Item -ItemType File -Force -Path C:\csn-setup-done.txt | Out-Null
Stop-Transcript
Restart-Computer -Force
