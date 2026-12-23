$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
& .\build.ps1
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /define:TESTS /codepage:65001 /win32icon:PerfLimiter.ico /win32manifest:app.manifest /r:System.Drawing.dll /r:System.Windows.Forms.dll /platform:x64 /optimize+ /warnaserror+ /out:out\Checks.exe src\*.cs tests\*.cs /main:PerfLimiter.Checks
if ($LASTEXITCODE) { throw 'Test compilation failed' }
& .\out\Checks.exe
if ($LASTEXITCODE) { throw 'Checks failed' }

# Start the distributable, confirm that a second launch forwards to it and
# exercise ordinary shutdown on the actual binary.
$app = Start-Process .\out\PerfLimiter.exe -PassThru
try {
  if (!$app.WaitForInputIdle(15000)) { throw 'Could not start dashboard' }
  for ($i=0; $i -lt 60; $i++) {
    $app.Refresh()
    if ($app.MainWindowTitle -eq 'PerfLimiter for Windows') { break }
    Start-Sleep -Milliseconds 200
  }
  if ($app.MainWindowTitle -ne 'PerfLimiter for Windows') { throw 'Dashboard missing' }
  $again = Start-Process .\out\PerfLimiter.exe -PassThru
  if (!$again.WaitForExit(6000) -or $again.ExitCode -ne 0) { throw 'Single instance failed' }
  if (!$app.CloseMainWindow() -or !$app.WaitForExit(6000) -or $app.ExitCode -ne 0) { throw 'Normal close failed' }
  Write-Host 'PASS actual portable executable startup, single instance and clean exit'
} finally {
  if (!$app.HasExited) { $app.Kill() }
}
$package = 'PerfLimiter-Windows-0.1.0-preview.1-x64.zip'
Compress-Archive -Path out\PerfLimiter.exe,LICENSE,README.md -DestinationPath "out\$package" -Force
$hash = (Get-FileHash "out\$package" -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $package" | Set-Content -Encoding ASCII "out\$package.sha256"
Write-Host "SHA256 $hash"
