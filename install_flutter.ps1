# Flutter SDK 安装脚本 (Windows)
# 自动下载并解压 Flutter SDK 到 %LOCALAPPDATA%\Flutter

$ErrorActionPreference = "Stop"

Write-Host "=== Flutter SDK 安装脚本 ===" -ForegroundColor Cyan
Write-Host ""

# 配置
# 版本必须满足 ai_chat_starter/pubspec.lock 的 flutter >=3.47.0 / dart >=3.13.0
$FlutterVersion = "3.50.4"  # 稳定版
$ArchiveName = "flutter_windows_$FlutterVersion-stable.zip"

# 国内镜像（直连 storage.googleapis.com 容易超时）；如不需要可改回官方源
$env:FLUTTER_STORAGE_BASE_URL = "https://storage.flutter-io.cn"
$env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"

$FlutterUrl = "$env:FLUTTER_STORAGE_BASE_URL/flutter_infra_release/releases/stable/windows/$ArchiveName"
$DownloadPath = "$env:TEMP\$ArchiveName"
$ExtractPath = "$env:LOCALAPPDATA\Flutter"
# Windows 版 Flutter SDK 提供的是 flutter.bat，没有 flutter.exe
$FlutterBin = "$ExtractPath\flutter\bin\flutter.bat"

# 检查是否已安装（zip 顶层目录即 flutter）
Write-Host "检查 Flutter 安装状态..." -ForegroundColor Yellow
$FlutterExists = Test-Path $FlutterBin

if (-not $FlutterExists) {
    Write-Host "Flutter 未安装，开始下载..." -ForegroundColor Green
    Write-Host "下载版本：$FlutterVersion" -ForegroundColor Cyan

    if (-not (Test-Path $ExtractPath)) {
        New-Item -ItemType Directory -Path $ExtractPath -Force | Out-Null
    }

    Write-Host "正在下载 Flutter SDK（约 1.9GB，可能需要几分钟）..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $FlutterUrl -OutFile $DownloadPath

    Write-Host "解压中（zip 顶层即 flutter 目录）..." -ForegroundColor Yellow
    $tar = Get-Command tar.exe -ErrorAction SilentlyContinue
    if ($tar) {
        & tar.exe -xf $DownloadPath -C $ExtractPath
    } else {
        Expand-Archive -Path $DownloadPath -DestinationPath $ExtractPath -Force
    }

    Remove-Item $DownloadPath -Force -ErrorAction SilentlyContinue

    if (-not (Test-Path $FlutterBin)) {
        Write-Host "解压后未找到 $FlutterBin，请检查下载与解压是否完整。" -ForegroundColor Red
        exit 1
    }
    Write-Host "Flutter 安装完成！" -ForegroundColor Green
} else {
    Write-Host "Flutter 已安装，版本：" -ForegroundColor Yellow
    & $FlutterBin --version
}

# 持久化到用户级环境变量：新开终端也能直接用 flutter 与国内镜像
$BinDir = "$ExtractPath\flutter\bin"
$UserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if ($UserPath -notlike "*$BinDir*") {
    $NewPath = if ([string]::IsNullOrEmpty($UserPath)) { $BinDir } else { "$UserPath;$BinDir" }
    [Environment]::SetEnvironmentVariable('Path', $NewPath, 'User')
}
[Environment]::SetEnvironmentVariable('FLUTTER_STORAGE_BASE_URL', 'https://storage.flutter-io.cn', 'User')
[Environment]::SetEnvironmentVariable('PUB_HOSTED_URL', 'https://pub.flutter-io.cn', 'User')
Write-Host "已写入用户级 PATH 与镜像变量（重开终端生效）" -ForegroundColor Green

# 开启 Windows 桌面支持
& $FlutterBin config --enable-windows-desktop | Out-Null

Write-Host ""
Write-Host "当前会话已设置镜像环境变量：" -ForegroundColor Gray
Write-Host "  FLUTTER_STORAGE_BASE_URL = $env:FLUTTER_STORAGE_BASE_URL"
Write-Host "  PUB_HOSTED_URL           = $env:PUB_HOSTED_URL"
Write-Host "Flutter 可执行文件：$FlutterBin"
Write-Host "请将以下目录加入 PATH：$ExtractPath\flutter\bin"
Write-Host ""
Write-Host "下一步操作：" -ForegroundColor Cyan
Write-Host "1. 运行 'cd ai_chat_starter'" -ForegroundColor White
Write-Host "2. 运行 'flutter pub get'" -ForegroundColor White
Write-Host "3. 运行 'flutter build windows --release'" -ForegroundColor White
Write-Host "4. 编译完成后，exe 文件将在 'build\windows\x64\runner\Release\' 目录" -ForegroundColor White

Write-Host ""
Write-Host "提示：" -ForegroundColor Yellow
Write-Host "- 首次运行需要安装 Microsoft Visual C++ 2015-2022 Redistributable" -ForegroundColor White
Write-Host "- 确保已安装 Windows 10/11 的开发者模式" -ForegroundColor White

Write-Host ""
Write-Host "脚本结束（不阻塞，便于自动化调用）。" -ForegroundColor Gray
