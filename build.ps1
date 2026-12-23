$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
New-Item -Path out -ItemType Directory -Force | Out-Null
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /codepage:65001 /r:System.Drawing.dll /r:System.Windows.Forms.dll /platform:x64 /optimize+ /warnaserror+ /target:winexe /win32icon:PerfLimiter.ico /win32manifest:app.manifest /out:out\PerfLimiter.exe src\*.cs /main:PerfLimiter.Program
if ($LASTEXITCODE) { throw 'Windows build failed' }
Write-Host 'Created out\PerfLimiter.exe'
