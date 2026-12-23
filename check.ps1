# Builds the app and its test program, runs all checks, and with -Package makes the ZIP, the installer and their checksums.
# The checks load the processor for about a minute and change the power plan for some seconds. They put everything back.
param([switch]$Package)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
& .\build.ps1
dotnet build tests\Checks.csproj -c Release -nologo -v q -o out\checks
if ($LASTEXITCODE) { throw 'The test program does not build' }
$env:PERFLIMITER_DATA = Join-Path $PSScriptRoot 'out\data'
Remove-Item $env:PERFLIMITER_DATA -Recurse -Force -ErrorAction SilentlyContinue
$bad = 0
& .\out\checks\Checks.exe
if ($LASTEXITCODE) { $bad++ }

# ---- the file people download
function Is($ok, $name, $got) { if ($ok) { Write-Host "  ok    $name  $got" } else { Write-Host "  FAIL  $name  $got"; $script:bad++ } }
function Plan { (powercfg /query SCHEME_CURRENT SUB_PROCESSOR) -join "`n" }
function Wait-For($what, $seconds = 10) { for ($i = 0; $i -lt $seconds * 5; $i++) { if (& $what) { return $true }; Start-Sleep -Milliseconds 200 }; return $false }
$exe = Join-Path $PSScriptRoot 'out\PerfLimiter.exe'
Write-Host 'the shipped file'
Remove-Item $env:PERFLIMITER_DATA -Recurse -Force -ErrorAction SilentlyContinue
$before = Plan
$app = Start-Process $exe -PassThru
Is (Wait-For { $app.Refresh(); $app.MainWindowTitle -eq 'PerfLimiter' }) 'opens its window'
$again = Start-Process $exe -PassThru
Is ($again.WaitForExit(8000) -and $again.ExitCode -eq 0) 'a second start hands over to the first'
Is ((Plan) -eq $before) 'starting changes nothing in Windows'
$q = Start-Process $exe '--quit' -PassThru; $null = $q.WaitForExit(15000)
Is ($q.ExitCode -eq 0 -and $app.WaitForExit(5000) -and $app.ExitCode -eq 0) '--quit ends it in order' "$($q.ExitCode)/$($app.ExitCode)"

# In the tray: memory and processor time
$app = Start-Process $exe '--tray' -PassThru
Start-Sleep 10; $app.Refresh(); $a = $app.TotalProcessorTime.TotalMilliseconds; Start-Sleep 20; $app.Refresh()
$share = ($app.TotalProcessorTime.TotalMilliseconds - $a) / 20000 / [Environment]::ProcessorCount * 100
Is ($share -lt 1.5) 'in the tray it needs little processor time' ('{0:0.00}% of the PC, {1:0} MB private memory, {2} handles' -f $share, ($app.PrivateMemorySize64 / 1MB), $app.HandleCount)
$q = Start-Process $exe '--quit' -PassThru; $null = $q.WaitForExit(15000); $null = $app.WaitForExit(5000)

# With a saved profile: a crash, and the end of the Windows session
New-Item $env:PERFLIMITER_DATA -ItemType Directory -Force | Out-Null
"profile=saver`nprofile.keep=1`ntold.tray=1" | Set-Content -Encoding ASCII (Join-Path $env:PERFLIMITER_DATA 'settings.txt')
$app = Start-Process $exe '--tray' -PassThru
Is (Wait-For { (Plan) -ne $before }) 'uses the saved profile at the start'
$app.Kill(); Is (Wait-For { (Plan) -eq $before }) 'killed: Windows settings are back'
$app = Start-Process $exe -PassThru
$null = Wait-For { (Plan) -ne $before }; $null = Wait-For { $app.Refresh(); $app.MainWindowHandle -ne 0 }
Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class W {
  delegate bool Each(IntPtr h, IntPtr p);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr p);
  [DllImport("user32.dll")] static extern int GetWindowThreadProcessId(IntPtr h, out int id);
  [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r);
  // What Windows does at a sign-out: it asks every window of the program, also the hidden ones, and then tells them.
  public static string SignOut(int pid) {
    var all = new List<IntPtr>(); EnumWindows((h, p) => { int id; GetWindowThreadProcessId(h, out id); if (id == pid) all.Add(h); return true; }, IntPtr.Zero); IntPtr r;
    foreach (var h in all) SendMessageTimeout(h, 0x11, IntPtr.Zero, new IntPtr(1), 2, 8000, out r);
    foreach (var h in all) SendMessageTimeout(h, 0x16, new IntPtr(1), new IntPtr(1), 2, 8000, out r);
    return all.Count + " windows"; } }
'@
Write-Host "  info  asked $([W]::SignOut($app.Id))"
Is ((Wait-For { (Plan) -eq $before }) -and $app.WaitForExit(6000)) 'end of the Windows session: settings are back and it has ended'
if (!$app.HasExited) { $app.Kill() }
$null = (Start-Process $exe "--report out\report-$env:COMPUTERNAME.txt" -PassThru).WaitForExit(20000)

if ($Package) {
  $version = (Get-Item $exe).VersionInfo.ProductVersion; $name = "PerfLimiter-Windows-$version-x64"; $dist = 'out\dist'
  Remove-Item $dist -Recurse -Force -ErrorAction SilentlyContinue; New-Item $dist -ItemType Directory | Out-Null
  Compress-Archive -Path $exe, LICENSE, README.md -DestinationPath "$dist\$name.zip"
  $iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
  if (!$iscc) { throw 'Inno Setup 6 is needed for the installer: https://jrsoftware.org/isdl.php' }
  & $iscc /Q "/DVersion=$version" installer\PerfLimiter.iss
  if ($LASTEXITCODE) { throw 'The installer does not build' }

  # Install, start from the installed place, update over a running copy, uninstall
  Write-Host 'the installer'
  $setup = Resolve-Path "$dist\$name-Setup.exe"; $target = "$env:LOCALAPPDATA\Programs\PerfLimiter\PerfLimiter.exe"; $quiet = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
  $p = Start-Process $setup $quiet -PassThru -Wait; Is ($p.ExitCode -eq 0 -and (Test-Path $target) -and (Get-FileHash $target).Hash -eq (Get-FileHash $exe).Hash) 'installs for this person, with the same file as in the ZIP' $p.ExitCode
  $app = Start-Process $target '--tray' -PassThru; Is (Wait-For { (Plan) -ne $before }) 'the installed copy works'
  $p = Start-Process $setup $quiet -PassThru -Wait; Is ($p.ExitCode -eq 0 -and $app.HasExited -and (Plan) -eq $before) 'an update ends the running copy in order first' $p.ExitCode
  $app = Start-Process $target '--tray' -PassThru; $null = Wait-For { (Plan) -ne $before }
  $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; if (!(Test-Path $run)) { New-Item $run | Out-Null }
  New-ItemProperty $run PerfLimiter -Value "`"$target`" --tray" -Force | Out-Null
  $p = Start-Process (Join-Path (Split-Path $target) 'unins000.exe') $quiet -PassThru -Wait; $null = Wait-For { !(Test-Path $target) }
  Is (!(Test-Path $target) -and (Plan) -eq $before -and !(Get-ItemProperty $run).PerfLimiter) 'uninstalling puts Windows back and leaves no program or start entry'
  foreach ($f in Get-ChildItem $dist -File) {
    $hash = (Get-FileHash $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$($f.FullName).sha256", "$hash  $($f.Name)`n")
    Write-Host "SHA-256 $hash  $($f.Name)  $($f.Length) bytes"
  }
}
if ($bad) { throw "$bad part(s) failed" }
Write-Host 'All checks passed'
