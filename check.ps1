$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
New-Item -Path out -ItemType Directory -Force | Out-Null
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /define:TESTS /r:System.Drawing.dll /r:System.Windows.Forms.dll /platform:x64 /optimize+ /warnaserror+ /out:out\Checks.exe src\*.cs tests\*.cs /main:PerfLimiter.Checks
if ($LASTEXITCODE) { throw 'Test compilation failed' }
& .\out\Checks.exe
if ($LASTEXITCODE) { throw 'Checks failed' }
