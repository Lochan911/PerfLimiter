A new app: Windows 11 look in dark and light, a small panel next to the clock, profiles, limits for whole apps, and an installer.

**This is an unsigned preview.** It passed its automated tests on virtual machines with Windows 11, Windows Server 2025 and Windows Server 2022. Windows 10 and physical PCs are untested. SmartScreen may warn you about an unknown publisher. Leave your Windows protections on and compare the SHA-256 first.

**Download**
- `…-x64-Setup.exe` installs for you only, without administrator rights.
- `…-x64.zip` is the same program without an installer.
- For Windows 11, or Windows 10 version 1903 and later, 64-bit Intel or AMD.

**New since 0.1.0-preview.1**
- A CPU limit now covers all processes of an app, several apps at once, and can apply every time an app runs.
- Balanced, Gaming, Local AI, Quiet and Power saving, or your own limit for the whole processor. “Check the effect” measures the difference.
- CPU speed, video memory, battery health, and one hour of history. Temperature, power and fan speed where the PC reports them.
- A list of what works on your PC, with the reason if something doesn’t.
- Your Windows settings go back when you quit, after a crash, and after a power cut at the next sign-in.
- Start with Windows and an update check. Both are off until you switch them on.

**Known limits**
- No fan control, no charge limit, no power limit for AMD and Intel graphics. The app names your maker’s tool.
- The NVIDIA power limit has only been tested with a simulated card. It never goes above the normal limit.
- Most PCs report no CPU temperature to programs without a driver. PerfLimiter installs none.
- Apps that run as administrator can’t be limited.

[Compatibility](https://github.com/OpenIteration/PerfLimiter/blob/windows/docs/COMPATIBILITY.md) · [How it is tested](https://github.com/OpenIteration/PerfLimiter/blob/windows/docs/TESTING.md) · [Mac downloads](https://github.com/OpenIteration/PerfLimiter/releases/latest)
