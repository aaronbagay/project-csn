# Exercise roadmap

The order of the lab exercises, and how far along they are. There are 25: one ATT&CK technique at a time first, then a full attack made of several techniques.

**Progress:** 1 of 25 done. Next: exercise 2.

This is a fresh start on the rebuilt lab. My earlier work on the first three techniques is in [HomeLab-Reports](https://github.com/aaronbagay/HomeLab-Reports) and doesn't count here.

## How to work through an exercise

| Step | What you do | You have at the end |
| --- | --- | --- |
| 1. Read | Look up the technique on [attack.mitre.org](https://attack.mitre.org) and read the test with `-ShowDetails`. Run nothing. | You can explain in one sentence what the attack does |
| 2. Predict | Write the hypothesis in a new report: which log, which events and fields, which process starts which, and what would prove you wrong. | Section 4 of the report, never edited afterward |
| 3. Attack | Start the VMs, check that events arrive in Elastic, run the test and note the time. | Proof that it ran on the victim |
| 4. Hunt | Find the attack in Elastic and compare it with your prediction. Only then write a query. | A query that finds the attack |
| 5. Detect | Save the query as a rule. Test it with a re-run, a harmless look-alike and a near miss. | A rule that you trust, with known gaps |
| 6. Report | Finish the report, export the rule to `detections/`, update the tables and restore the victim. | One finished exercise |

Finish one exercise before starting the next. If a prediction turns out wrong, keep it and explain why. That is a result too.

The tables below give a question for each exercise and leave out the event IDs, because working those out is step 2. For the same reason, open the old report of a repeated technique only after writing the new hypothesis.

### Commands for steps 1 and 3

On Kali, in `pwsh`. This example is for exercise 2:

```powershell
# Step 1: read the test. This runs nothing.
Invoke-AtomicTest T1059.001 -TestNumbers 17 -ShowDetails

# Step 3: connect (this asks for the password of csn on Windows), prepare,
# run the test, then clean up.
$sess = New-PSSession -HostName 10.10.20.10 -UserName csn
Invoke-AtomicTest T1059.001 -TestNumbers 17 -Session $sess -GetPrereqs
Invoke-AtomicTest T1059.001 -TestNumbers 17 -Session $sess
Invoke-AtomicTest T1059.001 -TestNumbers 17 -Session $sess -Cleanup
```

`-GetPrereqs` fetches what a test needs, which for most tests here is nothing. Exercise 1 uses `nmap` directly. From the host, `scripts/win11-clean-copy.sh restore` puts the victim back in its clean state. It needs a copy made once with `save`, before the first attack.

## ATT&CK and the Cyber Kill Chain

The roadmap uses [MITRE ATT&CK](https://attack.mitre.org), version 20. The [Cyber Kill Chain](https://www.lockheedmartin.com/content/dam/lockheed-martin/rms/documents/cyber/Gaining_the_Advantage_Cyber_Kill_Chain.pdf) describes an attack as seven stages in order. ATT&CK has no fixed order. It lists what attackers do (techniques, such as T1046), grouped by why they do it (tactics, such as Discovery). That makes ATT&CK better for single detections, and the Kill Chain better for telling the story of a whole attack.

There is no official translation between the two. This is the approximate one used here:

| Kill Chain stage | ATT&CK tactics | Exercises |
| --- | --- | --- |
| 1. Reconnaissance | Reconnaissance | None. Exercise 1 scans from inside the network, which ATT&CK calls Discovery. |
| 2. Weaponization | Resource Development | None. It happens on the attacker's side, where a defender has no logs. |
| 3. Delivery | Initial Access | 24, 25 |
| 4. Exploitation | Execution | 2, 3, 10, 24, 25 |
| 5. Installation | Persistence, Privilege Escalation | 4, 5, 6, 11, 12, 24, 25 |
| 6. Command and Control | Command and Control | 15, 21, 23, 24, 25 |
| 7. Actions on Objectives | Discovery, Credential Access, Lateral Movement, Collection, Exfiltration | 1, 8, 13, 14, 16 to 20, 24, 25 |
| No stage of its own | Stealth, Defense Impairment | 7, 9, 22 |

## Tier 1: one technique on Windows

**Goal:** learn to read Windows and Sysmon events and to write rules for them.
**Needs:** OPNsense, Elastic, Windows 11 and Kali. All of them exist.

| # | ATT&CK | Technique | Tactic | Suggested test | Question to answer | Status |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | T1046 | Network Service Discovery (port scan) | Discovery | `nmap` from Kali | What separates a scan from normal traffic, and what does a slow scan change? | Done |
| 2 | T1059.001 | PowerShell | Execution | 17 | Can you tell what an encoded command really did? | Not started |
| 3 | T1059.003 | Windows Command Shell | Execution | 1 | Which program started `cmd.exe`, and is that normal? | Not started |
| 4 | T1053.005 | Scheduled Task | Persistence | 1 | What shows that a task was created, and not only that a tool ran? | Not started |
| 5 | T1547.001 | Registry Run Keys | Persistence | 1 | Which program wrote the key, and what will it start? | Not started |
| 6 | T1136.001 | Create Local Account | Persistence | 8 | Who created the account, and was it made an administrator? | Not started |
| 7 | T1036.003 | Rename Legitimate Utilities | Stealth | 1 | How do you recognize a program that has a false name? | Not started |
| 8 | T1003.001 | LSASS Memory | Credential Access | 2 | Which programs may read the memory of LSASS, and which may not? | Not started |
| 9 | T1685.005 | Clear Windows Event Logs | Defense Impairment | 1 | What is left when the attacker deletes the evidence? | Not started |

- **Exercise 4:** check first that Windows is set to log changes to scheduled tasks.
- **Exercise 8:** Defender is on and may stop this one. A blocked attack still leaves events, so write down what you expect in both cases.
- **Exercise 9:** older sources call this technique T1070.001. ATT&CK has since replaced it with T1685.005.

**Move on when** you can take a test you don't know, predict its events and write a rule, without looking up the answer first.

## Tier 2: Linux, network and Active Directory

**Goal:** detect attacks on other systems, and see one attack in more than one kind of log.

### 2a: Linux

**Needs:** a Linux victim with auditd and Elastic Agent. Not built yet.

| # | ATT&CK | Technique | Tactic | Question to answer | Status |
| --- | --- | --- | --- | --- | --- |
| 10 | T1059.004 | Unix Shell (reverse shell) | Execution | When does a shell have a reason to open a network connection? | Not started |
| 11 | T1053.003 | Cron | Persistence | What are all the places where a cron job can hide? | Not started |
| 12 | T1098.004 | SSH Authorized Keys | Persistence | Who added the key, and has it been used? | Not started |
| 13 | T1087.001, T1082 | Local Account and System Information Discovery | Discovery | When do harmless commands add up to something suspicious? | Not started |

### 2b: Network

**Needs:** network logs in Elastic, from a Zeek/Suricata sensor or the Suricata built into OPNsense. Not built or decided yet. OPNsense sees traffic between networks, but not between two machines on the same one.

| # | ATT&CK | Technique | Tactic | Question to answer | Status |
| --- | --- | --- | --- | --- | --- |
| 14 | T1046 | Network Service Discovery, seen from the network | Discovery | What does the network show about exercise 1 that Windows didn't? | Not started |
| 15 | T1071.001, T1071.004 | Web Protocols and DNS | Command and Control | How do you find regular check-ins among normal traffic? | Not started |
| 16 | T1048 | Exfiltration Over Alternative Protocol | Exfiltration | How much data leaving, and to where, is unusual? | Not started |

### 2c: Active Directory

**Needs:** a Windows Server domain controller, with the Windows victim joined to it. Exercises 18 and 19 are better with a second Windows machine. Not built yet.

| # | ATT&CK | Technique | Tactic | Question to answer | Status |
| --- | --- | --- | --- | --- | --- |
| 17 | T1558.003 | Kerberoasting | Credential Access | What makes one ticket request suspicious among thousands? | Not started |
| 18 | T1550.002 | Pass the Hash | Lateral Movement | How does this logon differ from one with a password? | Not started |
| 19 | T1021.002, T1569.002 | SMB/Windows Admin Shares and Service Execution (PsExec) | Lateral Movement, Execution | Can you connect the events on both machines? | Not started |
| 20 | T1003.006 | DCSync | Credential Access | Who is allowed to ask a domain controller for this data? | Not started |

**Move on when** you have detected one technique in two kinds of logs, and trust at least one rule for stolen Active Directory credentials.

## Tier 3: a full attack

**Goal:** detect connected steps as one incident.
**Needs:** Caldera on its own VM. Not built yet. Exercise 24 also needs the machines of Tier 2.

| # | ATT&CK | Technique | Tactic | Question to answer | Status |
| --- | --- | --- | --- | --- | --- |
| 21 | T1071 | Application Layer Protocol, with a real agent | Command and Control | Does your rule from exercise 15 still work? | Not started |
| 22 | T1055 | Process Injection | Stealth, Privilege Escalation | How do you notice code running inside another program? | Not started |
| 23 | T1573, T1132 | Encrypted Channel and Data Encoding | Command and Control | What can you still see when you can't read the traffic? | Not started |
| 24 | Several | Chained attack: execution, discovery, credential access, lateral movement, exfiltration | Several | Can you rebuild the whole timeline from the logs alone? | Not started |

**Move on when** someone else can follow your timeline of a multi-step attack, and rules fired at more than one step.

## Capstone

| # | Exercise | Status |
| --- | --- | --- |
| 25 | Choose a real threat actor and plan an attack in their style. Run it, report what was detected and missed, improve the rules, then run it again and compare. | Not started |

## Keeping track

Status is **Not started**, **In progress** or **Done**. An exercise is done when:

- [ ] the victim's own logs show that the attack ran
- [ ] a saved query finds it
- [ ] a rule fired on the re-run, and the look-alike and near miss are tested
- [ ] the report is in `labs/` and the rule in `detections/`

Then update the status and the progress line here, the list in [`labs/README.md`](../labs/README.md) and the coverage table in the [main README](../README.md). Those two hold the results, so this page doesn't repeat them.

Test numbers belong to the version of Atomic Red Team pinned in `ansible/kali.yml`. Check them again after changing it.
