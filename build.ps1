# Builds out\PerfLimiter.exe. Needs the .NET SDK 8 or later: https://dotnet.microsoft.com/download
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
dotnet build PerfLimiter.csproj -c Release -nologo -v q -o out\app
if ($LASTEXITCODE) { throw 'Build failed' }
Copy-Item out\app\PerfLimiter.exe out\PerfLimiter.exe -Force
Write-Host "Created out\PerfLimiter.exe $((Get-Item out\PerfLimiter.exe).VersionInfo.ProductVersion)"
