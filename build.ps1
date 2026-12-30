#requires -Version 5.1
<#
WorkBuddy2API Panel for Magisk — 构建脚本（Windows PowerShell）

从 workbuddy2api-panel 的 GitHub Release 下载 wb2api（linux-arm64 / linux-amd64），
按 checksums.txt 校验 SHA-256，然后把模块文件与二进制打包成可直接刷入的 Magisk 模块 zip。

用法：
  powershell -ExecutionPolicy Bypass -File build.ps1
  powershell -ExecutionPolicy Bypass -File build.ps1 -Version 1.16.2 -Arch arm64
  powershell -ExecutionPolicy Bypass -File build.ps1 -Mirror ""            # 直连 GitHub
  powershell -ExecutionPolicy Bypass -File build.ps1 -UpdateJson "https://raw.githubusercontent.com/<OWNER>/<REPO>/main/update.json"
#>
param(
  [string]$Version = "1.16.2",
  [string[]]$Arch = @("arm64", "x86_64"),
  [string]$Mirror = "https://v4.gh-proxy.org/",
  [string]$OutDir = "dist",
  [string]$UpdateJson = "",
  [string]$CacheDir = ".cache",
  [switch]$SkipDownload
)

$ErrorActionPreference = "Stop"
$Repo = "yreidev/workbuddy2api-panel"
$Root = $PSScriptRoot
Set-Location $Root

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }

# ---------- 架构映射 ----------
$ArchMap = @{
  "arm64"  = @{ ABI = "arm64-v8a"; GOARCH = "arm64" }
  "x86_64" = @{ ABI = "x86_64";    GOARCH = "amd64" }
}
foreach ($a in $Arch) {
  if (-not $ArchMap.ContainsKey($a)) {
    throw "不支持的架构：$a（只支持 arm64、x86_64）"
  }
}

# ---------- 模块版本 ----------
$propText = Get-Content (Join-Path $Root "module.prop") -Raw -Encoding UTF8
if ($propText -notmatch "(?m)^version=v([^\s]+)") {
  throw "无法从 module.prop 解析 version="
}
$ModuleVersion = $Matches[1]
Write-Host "模块版本：v$ModuleVersion    上游 wb2api 版本：v$Version"

# ---------- 下载 & 校验 ----------
function Get-File([string]$Url, [string]$OutFile) {
  if (Test-Path $OutFile) { return }
  Write-Step "下载 $Url"
  $tmp = "$OutFile.part"
  Remove-Item $tmp -ErrorAction SilentlyContinue
  Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 600
  Move-Item -Force $tmp $OutFile
}

function Get-MirroredUrl([string]$Path) {
  if ($Mirror) { return $Mirror.TrimEnd("/") + "/" + $Path }
  return $Path
}

if (-not $SkipDownload) {
  New-Item -ItemType Directory -Force -Path (Join-Path $Root $CacheDir) | Out-Null
  $relBase = "https://github.com/$Repo/releases/download/v$Version"
  $checksumsFile = Join-Path $Root "$CacheDir\checksums-v$Version.txt"
  if (-not (Test-Path $checksumsFile)) {
    Get-File (Get-MirroredUrl "$relBase/checksums.txt") $checksumsFile
  }
  $sums = @{}
  foreach ($line in (Get-Content $checksumsFile)) {
    if ($line -match "^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$") {
      $sums[$Matches[2].Trim()] = $Matches[1].ToLower()
    }
  }

  foreach ($a in $Arch) {
    $goarch = $ArchMap[$a].GOARCH
    $asset = "wb2api-panel-v$Version-linux-$goarch.tar.gz"
    $archive = Join-Path $Root "$CacheDir\$asset"
    if (-not (Test-Path $archive)) {
      Get-File (Get-MirroredUrl "$relBase/$asset") $archive
    }
    if (-not $sums.ContainsKey($asset)) {
      throw "checksums.txt 里找不到 $asset 的 SHA-256，已中止"
    }
    $actual = (Get-FileHash -Algorithm SHA256 -Path $archive).Hash.ToLower()
    if ($actual -ne $sums[$asset]) {
      Remove-Item $archive -Force -ErrorAction SilentlyContinue
      throw "SHA-256 校验失败：$asset`n  期望：$($sums[$asset])`n  实际：$actual"
    }
    Write-Host "  SHA-256 校验通过：$asset"
  }
}

# ---------- 组装 staging ----------
$Stage = Join-Path $Root "build\stage"
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force -Path $Stage | Out-Null

Write-Step "复制模块文件到 staging"
foreach ($f in @("module.prop", "customize.sh", "service.sh", "action.sh", "uninstall.sh", "README.md")) {
  Copy-Item (Join-Path $Root $f) (Join-Path $Stage $f)
}
New-Item -ItemType Directory -Force -Path (Join-Path $Stage "scripts") | Out-Null
Copy-Item (Join-Path $Root "scripts\wb2api.sh") (Join-Path $Stage "scripts\wb2api.sh")
Copy-Item (Join-Path $Root "scripts\wb2api.conf") (Join-Path $Stage "scripts\wb2api.conf")
if (Test-Path (Join-Path $Stage "zoneinfo")) { Remove-Item -Recurse -Force (Join-Path $Stage "zoneinfo") }
Copy-Item -Recurse (Join-Path $Root "zoneinfo") (Join-Path $Stage "zoneinfo")
New-Item -ItemType Directory -Force -Path (Join-Path $Stage "docs") | Out-Null

foreach ($a in $Arch) {
  $goarch = $ArchMap[$a].GOARCH
  $abi = $ArchMap[$a].ABI
  $asset = "wb2api-panel-v$Version-linux-$goarch.tar.gz"
  $archive = Join-Path $Root "$CacheDir\$asset"
  if (-not (Test-Path $archive)) {
    throw "缺少 $archive；去掉 -SkipDownload 重新运行"
  }
  $extract = Join-Path $Root "build\extract-$goarch"
  if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
  New-Item -ItemType Directory -Force -Path $extract | Out-Null
  Write-Step "解压 $asset"
  & tar.exe -xzf $archive -C $extract
  if ($LASTEXITCODE -ne 0) { throw "解压失败：$archive" }

  $binDir = Join-Path $Stage "bin\$abi"
  New-Item -ItemType Directory -Force -Path $binDir | Out-Null
  Copy-Item (Join-Path $extract "wb2api") (Join-Path $binDir "wb2api")

  # 上游许可证与声明（随二进制一起分发）
  foreach ($doc in @("LICENSE", "NOTICE", "config.example.json", "README.md")) {
    $p = Join-Path $extract $doc
    if (Test-Path $p) {
      $dest = Join-Path (Join-Path $Stage "docs") $doc
      if ($doc -eq "README.md") { $dest = Join-Path $Stage "docs\README.upstream.md" }
      Copy-Item $p $dest -Force
    }
  }
}

# ---------- 写入版本信息 ----------
Write-Step "写入模块版本信息"
$propPath = Join-Path $Stage "module.prop"
$lines = Get-Content $propPath -Encoding UTF8
$out = New-Object System.Collections.Generic.List[string]
$hasUpdate = $false
foreach ($line in $lines) {
  if ($line -match "^version=") {
    $out.Add("version=v$ModuleVersion (wb2api v$Version)")
  } elseif ($line -match "^updateJson=") {
    if ($UpdateJson) { $out.Add("updateJson=$UpdateJson"); $hasUpdate = $true }
  } else {
    $out.Add($line)
  }
}
if ($UpdateJson -and -not $hasUpdate) { $out.Add("updateJson=$UpdateJson") }
[System.IO.File]::WriteAllLines($propPath, $out, (New-Object System.Text.UTF8Encoding($false)))

# ---------- 打包 ----------
New-Item -ItemType Directory -Force -Path (Join-Path $Root $OutDir) | Out-Null
$ZipName = "workbuddy2api-panel-magisk-v$ModuleVersion.zip"
$ZipPath = Join-Path $Root "$OutDir\$ZipName"
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }

Write-Step "打包 $ZipName"
$items = @("module.prop", "customize.sh", "service.sh", "action.sh", "uninstall.sh", "README.md", "scripts", "docs", "zoneinfo", "bin")
Push-Location $Stage
try {
  $argsList = @("-a", "-c", "-f", $ZipPath) + $items
  & tar.exe @argsList
  if ($LASTEXITCODE -ne 0) { throw "tar 打包失败" }
} finally {
  Pop-Location
}

# 校验 zip 是否包含预期条目
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
try {
  $names = $zip.Entries | ForEach-Object { $_.FullName }
  foreach ($need in @("module.prop", "customize.sh", "service.sh", "action.sh", "uninstall.sh", "scripts/wb2api.sh", "scripts/wb2api.conf", "zoneinfo/Asia/Shanghai")) {
    if ($names -notcontains $need) { throw "zip 缺少条目：$need" }
  }
  foreach ($a in $Arch) {
    $abi = $ArchMap[$a].ABI
    if ($names -notcontains "bin/$abi/wb2api") { throw "zip 缺少条目：bin/$abi/wb2api" }
  }
} finally {
  $zip.Dispose()
}

$size = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
Write-Host ""
Write-Host "构建完成：$ZipPath （$size MB）" -ForegroundColor Green
Write-Host "架构：$($Arch -join ', ')"
Write-Host "刷入方式：Magisk / KernelSU / APatch 模块页 → 从本地安装 → 选择上面的 zip → 重启设备"
