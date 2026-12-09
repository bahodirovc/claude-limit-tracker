# Claude Code Approval Bridge + Permanent ngrok Static Domain
$ErrorActionPreference = 'Stop'
$bridgeDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$hookScript = Join-Path $bridgeDir 'claude_permission_hook.py'
$serverScript = Join-Path $bridgeDir 'approval_server.py'
$ngrokExe = Join-Path $bridgeDir 'ngrok.exe'
$ngrokCfgFile = Join-Path $bridgeDir 'ngrok_config.json'

# 1. ~/.claude/settings.json ga PermissionRequest hook ni avtomatik ulash
$claudeDir = Join-Path $env:USERPROFILE '.claude'
$settingsPath = Join-Path $claudeDir 'settings.json'
if (-not (Test-Path $claudeDir)) {
    New-Item -ItemType Directory -Path $claudeDir -Force | Out-Null
}

$hookCommand = "python `"$hookScript`""
if (Test-Path $settingsPath) {
    $settings = Get-Content $settingsPath -Raw | ConvertFrom-Json
} else {
    $settings = [PSCustomObject]@{}
}

if (-not ($settings.PSObject.Properties.Name -contains 'hooks')) {
    $settings | Add-Member -NotePropertyName 'hooks' -NotePropertyValue ([PSCustomObject]@{})
}

$permHookEntry = @(
    [PSCustomObject]@{
        matcher = '*'
        hooks = @(
            [PSCustomObject]@{
                type = 'command'
                command = $hookCommand
            }
        )
    }
)

if ($settings.hooks.PSObject.Properties.Name -contains 'PermissionRequest') {
    $settings.hooks.PermissionRequest = $permHookEntry
} else {
    $settings.hooks | Add-Member -NotePropertyName 'PermissionRequest' -NotePropertyValue $permHookEntry
}

$settings | ConvertTo-Json -Depth 10 | Set-Content -Path $settingsPath -Encoding UTF8
Write-Host "Claude Code hook tayyor: $settingsPath" -ForegroundColor Green

# 2. ngrok sozlamalarini tekshirish (faqat 1-marta so'raladi)
$ngrokDomain = ''
if (Test-Path $ngrokCfgFile) {
    try {
        $cfg = Get-Content $ngrokCfgFile -Raw | ConvertFrom-Json
        $ngrokDomain = ($cfg.domain -as [string]).Trim()
    } catch {}
}

if ([string]::IsNullOrWhiteSpace($ngrokDomain) -and (Test-Path $ngrokExe)) {
    Write-Host ""
    Write-Host "=== NGROK BIR MARTALIK SOZLASH (bepul doimiy domen) ===" -ForegroundColor Cyan
    Write-Host "1. https://dashboard.ngrok.com saytida bepul kiring (Google bilan)."
    Write-Host "2. 'Your Authtoken' bo'limidan tokenni nusxalang."
    Write-Host "3. 'Cloud Edge -> Domains' bo'limida 1 ta bepul domen yarating (masalan: my-name.ngrok-free.app)."
    Write-Host "   (Agar hozircha kiritmasangiz, Enter bosing - vaqtinchalik localhost.run ishlaydi.)"
    Write-Host ""
    $tokenInput = (Read-Host "ngrok Authtoken (yoki bo'sh qoldiring)").Trim()
    if (-not [string]::IsNullOrWhiteSpace($tokenInput)) {
        & $ngrokExe config add-authtoken $tokenInput
        $domainInput = (Read-Host "Doimiy ngrok domeningiz (masalan: my-name.ngrok-free.app)").Trim()
        $domainInput = $domainInput -replace '^https?://', '' -replace '/$', ''
        if (-not [string]::IsNullOrWhiteSpace($domainInput)) {
            $ngrokDomain = $domainInput
            @{ domain = $ngrokDomain } | ConvertTo-Json | Set-Content -Path $ngrokCfgFile -Encoding UTF8
        }
    }
}

# 3. approval_server.py ni fon jarayonida ishga tushirish
$serverProc = Start-Process -FilePath 'python' -ArgumentList "`"$serverScript`"" -NoNewWindow -PassThru
Start-Sleep -Seconds 1

$tokenFile = Join-Path $bridgeDir '.bridge_token'
$authToken = if (Test-Path $tokenFile) { (Get-Content $tokenFile -Raw).Trim() } else { '(topilmadi)' }

try {
    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host "  Auth Token : $authToken" -ForegroundColor Yellow
    if (-not [string]::IsNullOrWhiteSpace($ngrokDomain) -and (Test-Path $ngrokExe)) {
        Write-Host "  Doimiy URL : https://$ngrokDomain" -ForegroundColor Green
        Write-Host "  (Telefon avtomatik ulanadi - bu oynani yopmang!)" -ForegroundColor Gray
        Write-Host "========================================================" -ForegroundColor Cyan
        & $ngrokExe http --domain=$ngrokDomain 8765
    } else {
        Write-Host "  Vaqtinchalik tunnel (localhost.run) ochilmoqda..." -ForegroundColor Yellow
        Write-Host "========================================================" -ForegroundColor Cyan
        & ssh -o StrictHostKeyChecking=no -o ServerAliveInterval=30 -R 80:127.0.0.1:8765 nokey@localhost.run
    }
} finally {
    if ($serverProc -and -not $serverProc.HasExited) {
        Stop-Process -Id $serverProc.Id -Force -ErrorAction SilentlyContinue
    }
}
