# Flutter SDK 安装脚本 (Windows)
# 此脚本将自动下载并安装 Flutter SDK

$ErrorActionPreference = "Stop"

Write-Host "=== Flutter SDK 安装脚本 ===" -ForegroundColor Cyan
Write-Host ""

# 配置
$FlutterVersion = "3.24.0"  # 稳定版
$FlutterUrl = "https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_$FlutterVersion.zip"
$DownloadPath = "$env:TEMP\flutter.zip"
$ExtractPath = "$env:LOCALAPPDATA\Flutter"
$FlutterBin = "$ExtractPath\bin\flutter.exe"
$InstallDir = "$ExtractPath\flutter_windows_$FlutterVersion"

# 检查是否已安装
Write-Host "检查 Flutter 安装状态..." -ForegroundColor Yellow
$FlutterExists = Test-Path $FlutterBin

if (-not $FlutterExists) {
    Write-Host "Flutter 未安装，开始下载..." -ForegroundColor Green
    Write-Host "下载版本：$FlutterVersion" -ForegroundColor Cyan
    
    # 创建目录
    if (-not (Test-Path $ExtractPath)) {
        New-Item -ItemType Directory -Path $ExtractPath -Force | Out-Null
    }
    
    # 下载 Flutter
    Write-Host "正在下载 Flutter SDK..." -ForegroundColor Yellow
    Invoke-WebRequest -Uri $FlutterUrl -OutFile $DownloadPath
    
    Write-Host "解压中..." -ForegroundColor Yellow
    Expand-Archive -Path $DownloadPath -DestinationPath $InstallDir -Force
    
    # 移动文件
    Move-Item -Path "$InstallDir\*" -Destination $ExtractPath -Force
    
    # 清理临时文件
    Remove-Item $DownloadPath -Force
    
    Write-Host "Flutter 安装完成！" -ForegroundColor Green
} else {
    Write-Host "Flutter 已安装，版本：" -ForegroundColor Yellow
    & $FlutterBin --version
}

Write-Host ""
Write-Host "下一步操作：" -ForegroundColor Cyan
Write-Host "1. 运行 'cd ai_chat_starter'" -ForegroundColor White
Write-Host "2. 运行 'flutter pub get'" -ForegroundColor White
Write-Host "3. 运行 'flutter build windows --release'" -ForegroundColor White
Write-Host "4. 编译完成后，exe 文件将在 'build\windows\x64\runner\Release\" 目录" -ForegroundColor White

Write-Host ""
Write-Host "提示：" -ForegroundColor Yellow
Write-Host "- 首次运行需要安装 Microsoft Visual C++ 2015-2022 Redistributable" -ForegroundColor White
Write-Host "- 确保已安装 Windows 10/11 的开发者模式" -ForegroundColor White

Write-Host ""
Write-Host "按 Enter 键退出..."
Read-Host
