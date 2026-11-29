# Packaged apps under another identity: research notes

[Русская версия](MSIX_RND_RU.md)

Notes from trying to run several isolated instances of a packaged (MSIX) Windows app, each under its own identity. The work started with "run the app as a hidden Windows user on my desktop" and ended with `--user-data-dir`, which `claude0.cmd` uses now.

Test machine: Windows 11, build 10.0.28000.

## 1. Goal

Run instances 2, 3 and so on of an app, each with its own identity, in windows on the current interactive desktop.

The first plan was hidden local accounts (`metrovu<n>`, "vu" below): start the app as another local user, but show it on my own desktop. Targets were packaged desktop apps (WhatsApp, Claude), and later a pure UWP app (Calculator) as the hardest case.

## 2. What works out of the box

Starting a packaged app as yourself, the owner of the session, is simple:

```
explorer.exe shell:AppsFolder\<PackageFamilyName>!<AppId>
Start-Process "shell:AppsFolder\<AUMID>"
```

Both go through `ShellExecute` to `IApplicationActivationManager::ActivateApplication` in your session. The AUMID is `PackageFamilyName!AppId`. It can be taken from `Get-StartApps` or from the `Application` entries in the package manifest. A package may declare several of them: Claude has `Claude`, `SshAskpass`, `SshProxy` and `MakeDataFolder`.

Everything below is about doing the same as a different user.

## 3. Running as another user

Each step fixed the previous error and ran into the next one.

| # | Attempt | Result | Cause |
|---|---|---|---|
| 1 | `PsExec -u vu -i` | `Couldn't install PSEXESVC service: Access denied` | UAC filters the token of a local account when the service is installed over loopback. Fixed with `LocalAccountTokenFilterPolicy=1`, removing a stale `PSEXESVC` and making sure `LanmanServer` runs. Even then PsExec does not load the user profile, so step 4 fails anyway. |
| 2 | `Start-Process -Credential` | `The parameter is incorrect` | It is built on `CreateProcessWithLogonW`, which failed when called from an elevated process. Elevation is required to create users and write to HKLM, so this path was dropped. |
| 3 | `LogonUser` + `CreateProcessWithTokenW` | the process starts | `CreateProcessWithTokenW` needs only `SeImpersonatePrivilege`, which administrators have, and works from an elevated process. |
| 4 | `Add-AppxPackage -Register` as vu | `0x80073D19` and `0x80070002`, "could not determine the profile type" | The vu profile was not loaded. Fixed with `CreateProfile`, `LOGON_WITH_PROFILE` and `CreateEnvironmentBlock`. |
| 5 | starting a child process | `0xC0000142` (`STATUS_DLL_INIT_FAILED`) | vu had no access to `winsta0\default`, the window station and desktop. `CreateProcessWithTokenW` does not grant it. Fixed by adding the vu SID to both DACLs with `GetUserObjectSecurity` / `SetUserObjectSecurity`. |
| 6 | package registered, then `Start-Process shell:AppsFolder\...` | `Access is denied` | Activation through `ShellExecute` needs the shell of that user in the session (explorer, sihost). A logon made this way has none. |
| 7 | `IApplicationActivationManager::ActivateApplication` via COM | `E_ACCESSDENIED` from `CoCreateInstance` | Activation is tied to the user who is logged on to the session. vu does not own the session. |
| 8 | `CreateProcess` of the packaged `.exe` as vu | `ERROR_ACCESS_DENIED` (5) | A packaged exe cannot be started without package identity. |
| 9 | `CreateProcess` with the package name proc-thread attribute, value `0x00020019` | `UpdateProcThreadAttribute`: `ERROR_BAD_LENGTH` (24) | `0x00020019` is attribute number 25, which current SDK headers define as `PROC_THREAD_ATTRIBUTE_MACHINE_TYPE`, a fixed 2-byte value. Hence the length error. The package name attribute is not in the public SDK; unofficial headers (phnt) list it as number 8, `0x00020008`. Not retested with that value. |

## 4. Why pure UWP is out of reach

A Windows logon consists of three separate layers:

1. **Security logon.** `LogonUser` creates a token and an LSA logon session. Can be done from code.
2. **Profile.** `LoadUserProfile` / `CreateProfile` mounts the registry hive and the profile folders. Can be done from code.
3. **Interactive session.** Window station, desktop, shell and the services UWP needs: `sihost`, `RuntimeBroker`, the per-user state repository, the AppContainer broker. Only Session Manager and Winlogon create it, in response to a real connection: console, RDP or fast user switching.

Impersonation works inside an existing session: it borrows a token for access checks but cannot create layer 3. I found no documented user-mode API that creates an interactive session with all of this running for an arbitrary user. UWP data is keyed by user SID and package and is served by services bound to the session, and the app window belongs to the shell of the session owner.

So running a pure UWP app as user B on the desktop of user A is not supported at all. To give user B a working UWP environment, B needs a real session (RDP to `localhost` or fast user switching), and the app then lives in that session's window. Client editions of Windows allow only one active session at a time unless patched (RDP Wrapper).

Full-trust packaged apps (Claude) could in theory be started as another user with the package proc-thread attribute (step 9). That attribute is undocumented and may change between Windows builds, so this path was rejected.

## 5. Switch to `--user-data-dir`

Claude desktop is an Electron app, its manifest has `EntryPoint="Windows.FullTrustApplication"`. Electron accepts `--user-data-dir`, so separate data directories give separate logins without any extra Windows user.

Checked in practice: `...\Claude.exe --user-data-dir=<path>` started by the session owner works and creates the directory. Two conclusions:

- the session owner may start the packaged exe directly; the `ERROR_ACCESS_DENIED` from step 8 applies only to another user;
- isolating instances needs nothing more than one data directory per instance. No hidden users, no native calls, no package identity tricks.

That became `claude0.cmd`: find the exe of the package, pick a free slot (`direct_<hash>` under `%LocalAppData%\Claude-Data`) and start Claude with that `--user-data-dir`.

### Side findings

- **The `claude://` protocol** does not bypass activation. For packaged apps the protocol handler is a `DelegateExecute` COM shim, which leads to the same activation. For a full-trust app the exe simply gets the URI in its command line, which does not help with multiple instances.
- **The launch has to be detached.** If Claude's parent is a console (powershell, cmd), Electron attaches to it and prints its debug log there. Starting it with `cmd /c start "" "<exe>" <args>` detaches it from the console and the process tree.
- **A slot is busy** while `Win32_Process.CommandLine` of some running `Claude.exe` contains the slot directory.

## 6. Which method to use

| Scenario | Method |
|---|---|
| Several instances of an Electron app packaged as MSIX (Claude) | One `--user-data-dir` per instance, same Windows user. This repository. |
| A separate identity backed by a real Windows account, any app including pure UWP | One RDP loopback or fast user switching session per user. Creating users as in metrovu still applies; the app runs in that session's window. |
| Pure UWP as another user on your own desktop | Not possible, see section 4. |
