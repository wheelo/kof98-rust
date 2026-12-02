# Build kof98-rust for Windows (x64) into dist\windows\kof98-rust\.
#
#   powershell -ExecutionPolicy Bypass -File app\windows\build.ps1 [-Roms C:\path\to\kof98]
#
# Needs: Rust with the msvc toolchain (rustup target add x86_64-pc-windows-msvc), Visual Studio
# 2022+ ("Desktop development with C++"), Windows SDK. The shaders are compiled at *run* time by
# D3DCompile, so no fxc/dxc step is required.
#
# Protocol note: this repository was written on macOS and has no Windows toolchain available, so
# this script and app\windows\presenter.c have not been compiled yet. Expect to fix small compiler
# details on the first run; the C ABI, the shader source and the behaviour mirror the macOS host.
param(
    [string]$Roms = "",
    [string]$Configuration = "Release"
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Resolve-Path (Join-Path $here "..\..")
$dist = Join-Path $root "dist\windows\kof98-rust"

Write-Host "== cargo (release, x86_64-pc-windows-msvc)"
Push-Location $root
cargo build --release --offline --target x86_64-pc-windows-msvc
if ($LASTEXITCODE -ne 0) { Pop-Location; throw "cargo build failed" }
Pop-Location

$lib = Join-Path $root "target\x86_64-pc-windows-msvc\release\portable_kof98.lib"
if (-not (Test-Path $lib)) { throw "missing $lib - is the msvc target installed?" }

Write-Host "== app folder"
if (Test-Path $dist) { Remove-Item -Recurse -Force $dist }
New-Item -ItemType Directory -Force -Path $dist | Out-Null

Write-Host "== compile presenter"
# cl.exe comes from a Developer Command Prompt; fall back to locating it through vswhere.
$cl = (Get-Command cl.exe -ErrorAction SilentlyContinue)
if (-not $cl) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($vs) {
            $vcvars = Join-Path $vs "VC\Auxiliary\Build\vcvars64.bat"
            Write-Host "using $vcvars (run this script from a Developer PowerShell for full parity)"
        }
    }
    throw "cl.exe not on PATH - open 'Developer PowerShell for VS' and re-run this script"
}

Push-Location $dist
cl.exe /nologo /O2 /W3 /D_CRT_SECURE_NO_WARNINGS `
    "$here\presenter.c" `
    /I"$root\src" `
    /Fe:kof98-rust.exe `
    /link "$lib" user32.lib gdi32.lib d3d11.lib d3dcompiler.lib dxgi.lib
if ($LASTEXITCODE -ne 0) { Pop-Location; throw "cl failed" }
Pop-Location

Copy-Item (Join-Path $root "gpu\filters.hlsl") (Join-Path $dist "filters.hlsl") -Force
Copy-Item (Join-Path $root "README.md") (Join-Path $dist "README.md") -Force

if ($Roms -ne "") {
    $romDir = Join-Path $dist "roms"
    New-Item -ItemType Directory -Force -Path $romDir | Out-Null
    Copy-Item "$Roms\*" $romDir -Force
    Write-Host "copied ROMs from $Roms"
}

Write-Host ""
Write-Host "built: $dist\kof98-rust.exe"
Write-Host "run:   `"$dist\kof98-rust.exe`" [rom-dir]"
