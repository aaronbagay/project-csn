# Lab 01: Network Service Discovery (T1046)

Analyst: Aaron · January 1, 2027 (local / UTC): · Tier: 1 · Victim host: Windows 11

## 1. Result

My first detection rule caught a slow port scan in 52 seconds but gaps remain, and it will require more work for it to secure a system against a network service discovery attempt using port scans.

- **Technique executed on victim:** Yes (proof: see section 6)
- **Detected on first run:** Yes, by hunting
- **Detection rule written:** Yes: CSN - Port Scan against Windows
- **Fired on re-run:** Yes, January 1, 20:11:58 / January 2, 02:11:58 UTC
- **Verdict:** Gap remains

## 2. Objective and ATT&CK mapping

This exercise taught me how to look for network service discovery attempts using nmap port scans.

| Tactic | Technique | Sub-technique | Observed evidence supporting the mapping |
| --- | --- | --- | --- |
| Discovery (TA0007) | Network Service Discovery (T1046) | None | One computer (Kali, 10.10.30.10) tried up to 1,000 different ports on Windows in under 5 seconds. Windows logged 5152 for 999 ports, 5157 for 135, 139 and 445, and Sysmon event 3 for port 22 with -sT. |


## 3. Environment (only what changed since the last lab)

- VMs: Kali (attacker), Windows 11 (victim), Elastic, OPNsense
- Log sources: Sysmon and the Windows Security log

## 4. Hypothesis (written BEFORE running the test)

If I run a fast scan with nmap from my Kali virtual machine, then svchost.exe on the Windows virtual machine would return sysmon event 3 with network connection creation event. A fast port scan would hit at least 10 ports per second during a fast scan, and filtering for these unique ports within a 1 second window separates normal traffic from port scans. Blocked and closed ports should not be reported with sysmon event code 3, because that means the connection went through, so then that means there are two different code for blocked connection and packet dropped. Connection to open ports should be logged with event code 3.

If I run a slow scan with nmap from my Kali virtual machine, then svchost.exe on the Windows virtual machine would return sysmon event 3 with network connection creation. A slow port scan would hit at least 10 ports per 15 seconds during a slow scan. Filtering for these unique ports within a 15 second window separates normal traffic from port scans. The event behaviour should be the same as a fast scan agains a slow scan as described above.

I'm wrong if one of these scenarios for a port scan is true:
    - Normal network activity logs all ports and there are no unique ports hit reported.
    - All ports (open, closed, or blocked) does not return sysmon event 3.
    - Hits on open ports are not logged.
    - Hits on both blocked and closed ports are with event 3.
    - Event behaviour changes between a fast scan and slow scan.


## 5. Emulation

| Time (local / UTC) | Phase (prep / attack / cleanup) | Command | Purpose |
| --- | --- | --- | --- |
| 15:24:26 / 21:24:26 | attack | `sudo nmap -sS -Pn -p 1-1000 -T4 -oN fast-sS.txt 10.10.20.10` | Fast half-open scan |
| 15:26:34 / 21:26:34 | attack | `nmap -sT -Pn -p 1-1000 -T4 -oN fast-sT.txt 10.10.20.10` | Fast full-connection scan |
| 17:51:48 / 23:51:48 | attack | `sudo nmap -sS -Pn -p 22,130-147,445 --scan-delay 1.5s -oN slow-sS.txt 10.10.20.10` | Slow half-open scan |
| 17:55:03 / 23:55:03 | attack | `nmap -sT -Pn -p 22,130-147,445 --scan-delay 1.5s -oN slow-sT.txt 10.10.20.10` | Slow full-connection scan |
| 18:40:02 / 00:40:02 (Jan 2) | attack | `sudo nmap -sS -Pn -p 136 --reason -oN closed-sS.txt 10.10.20.10` | Port 136 with an allow rule |
| 18:41:03 / 00:41:03 (Jan 2) | attack | `nmap -sT -Pn -p 136 --reason -oN closed-sT.txt 10.10.20.10` | Port 136 with an allow rule |
| 18:52, 18:55:06 / 00:52, 00:55:06 (Jan 2) | attack | `sudo nmap -sS -Pn -p 136 --reason -oN stealthoff-sS.txt 10.10.20.10` | Closed port, stealth mode off (run twice) |
| 18:54:06 / 00:54:06 (Jan 2) | attack | `nmap -sT -Pn -p 136 --reason -oN stealthoff-sT.txt 10.10.20.10` | Closed port, stealth mode off |
| after 18:55 / 00:55 (Jan 2) | cleanup | Removed the stealth mode setting and the test rule, then restarted Windows | Back to normal |
| 20:11:06 / 02:11:06 (Jan 2) | attack | `nmap -sT -Pn -p 22,130-147,445 --scan-delay 1.5s -oN retest-slow-sT.txt 10.10.20.10` | Rule test |
| 20:21:04 / 02:21:04 (Jan 2) | attack | `nmap -sT -Pn -p 22,130-136,445 -T4 -oN nearmiss-sT.txt 10.10.20.10` | Near miss test |

## 6. Evidence

- nmap found port 22 open, and 999 ports filtered in both scans, each in under 5 seconds.

**Proof that it ran**

**FAST SCAN**

| Events from Kali | `-sS` | `-sT` | Ports | Program named |
| --- | --- | --- | --- | --- |
| 5152, packet dropped | 1998 | 2006 | the 999 filtered ports | |
| 5157, connection blocked | 6 | 6 | 135, 139, 445 | svchost.exe (135), System (139, 445) |
| Sysmon 3, connection | 0 | 4 | 22| sshd.exe |

**SLOW SCAN**

| Events from Kali | `-sS` | `-sT` | Ports |
| --- | --- | --- | ---|
| 5152 | 38 | 77 | the 19 filtered ports|
| 5157 | 6 | 12 | 135, 139, 445 |
| Sysmon 3 | 0 | 4 | 22 |
| Unique ports in the 15s slice | 5 | 7 | |

**Process chain**

- Not Applicable. The scan came over the network, so there's no chain of programs on Windows.

**Query**
- logs-* with `source.ip : "10.10.30.10"`

**Hypothesis check:**
- What matched:
    - The only Sysmon event code 3 appeared on port 22 `sshd.exe` which is an open port on `-sT`. Both `-sS` and `-sT` returned `event.code` `5152` for packet dropped and `5157` for connections blocked. Closed ports aren't reported with event 3.
    - Fast scans hit more than 10 ports per second,
    - The event codes were the same for both fast and slow scans.

- What didn't:
    - I predicted svchost.exe, but event 3 named sshd.exe. I also predicted that open ports would be logged with event 3, but port 22 was only logged for -sT, not -sS. In the slow scans, there were fewer than 10 unique ports in a 15 second window.
    -  Closed port test: I predicted event 3 for -sT on port 136 because I thought something would be listening. Nothing was listening, so no connection was completed and Windows logged no event at all.

- What I learned: There were two drops per port because nmap encountered filtered ports from our target range of ports 1 - 1000, and nmap retries each filtered port once within our scans. A 5157 event appeared in both -sS and -sT on ports 135, 139, and 445 (RPC, NetBIOS and SMB), because a program was listening on those ports but Windows Firewall blocked the connection. Ports `22, 135, 139, and 445` are the only ports between 1 and 1000 with a program listening, as listed by `netstat -ano -p TCP | findstr LISTENING`. Stealth mode dropped the packets to the unused ports, and a port only showed as `closed` with stealth mode off and an allow rule.

- Normal traffic: the Elastic VM's packets from port 9200 to temporary ports on Windows are dropped and logged as 5152. Usually 7 to 9 unique ports in 60 seconds, and 10 once after a restart. Counting unique ports alone does not fully separate a scan from normal traffic. This is avoided by counting only ports below 49152.

## 7. Detection rule

- Name: CSN - Port Scan against Windows
- Type: ES|QL
- Severity: Medium
- ATT&CK Mapping: Network Service Discovery T1046
- Schedule: Every 1 minute, 1 minute look-back
- Source: Written from scratch

```ESQL
FROM logs-* | WHERE event.code in ("5152", "3") and destination.port < 49152
|STATS unique_ports = COUNT_DISTINCT(destination.port) BY source.ip | WHERE unique_ports >= 10
| SORT unique_ports DESC | Limit 10
```

## 8. Test cases

| # | Case | Expected | Actual | Pass |
| --- | --- | --- | --- | --- |
| 1 | Re-run of the slow -sT scan | Alert fires | 2 alerts for 10.10.30.10, the first after 52 seconds | Yes |
| 2 | Look-alike: 12 SSH logins from the Ubuntu host | No alert | No alert; 12 events logged, 1 unique port | Yes |
| 3 | Near miss: -sT scan of 9 ports | No alert | No alert; 24 events logged, 9 unique ports | Yes |


## 9. False positives and gaps

- Gaps: with this logging, a scan of closed ports leaves no trace on Windows. You normally can see scans of unused ports because stealth mode drops those packets, and Windows logs the drops.
-  If an attacker plants a program that listens on a port, and the firewall allows it, that port becomes open. Connecting to that single port would not trigger this rule, because it needs 10 different ports.
- What this rule would miss:
    - very slow scans, such as 15 seconds between attempts,
    - scans fewer than 10 ports, or only ports 49152 upwards,
    - closed ports when stealth mode is off.
- One scan can raise more than one alert.

## 10. Next steps

- Adding scanned computer's name on the alert.
- Adding rules to catch slower scans.
- Adding rules to catch scans with less than 10 ports or ports scan range above 49152.
- Figure out rules for a scan that can raise more than one alert.
