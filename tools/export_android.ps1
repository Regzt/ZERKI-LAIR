<#
Сборка APK для Android (Godot 4.8, Windows)

Примеры:
  powershell -ExecutionPolicy Bypass -File tools\export_android.ps1
  powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -Debug
  powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -Install     # + установка на телефон по USB
  powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -PlayKey      # подписать ключом для Google Play

Ключ для Google Play: положи файл в D:\Android\keys\release.keystore и заполни
$PlayKeystore / $PlayKeystoreUser / $PlayKeystorePass ниже.
#>
param(
    [switch]$Debug,
    [switch]$Install,
    [switch]$PlayKey
)

$ErrorActionPreference = 'Stop'

# ---------- пути к инструментам ----------
$Godot     = "D:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
$GodotData = "D:\SteamLibrary\steamapps\common\Godot Engine\editor_data"
$Jdk       = "D:\Android\jdk17"
# Android SDK на разных машинах лежит либо в D:\Android\Sdk, либо в профиле пользователя.
$SdkCandidates = @("D:\Android\Sdk", "$env:LOCALAPPDATA\Android\Sdk")
$Sdk       = $SdkCandidates | Where-Object { Test-Path -LiteralPath (Join-Path $_ "build-tools") } | Select-Object -First 1
if (-not $Sdk) { throw "Не найден Android SDK. Проверь пути: $($SdkCandidates -join ', ')" }
$DebugKeystore = "$GodotData\keystores\debug.keystore"

# Ключ для публикации в Google Play (как создать — см. ANDROID_EXPORT.md)
$PlayKeystore     = "D:\Android\keys\release.keystore"
$PlayKeystoreUser = "zerki"
$PlayKeystorePass = ""

# ---------- проверки ----------
if (-not (Test-Path $Godot))              { throw "Не найден Godot: $Godot" }
if (-not (Test-Path "$Jdk\bin\java.exe")) { throw "Не найден JDK 17: $Jdk" }
if (-not (Test-Path "$Sdk\build-tools"))  { throw "Не найден Android SDK: $Sdk" }

$ProjectDir = Split-Path -Parent $PSScriptRoot

# ---------- ключ подписи ----------
if ($PlayKey) {
    if (-not $PlayKeystorePass)         { throw 'Заполни $PlayKeystorePass в скрипте (пароль твоего ключа).' }
    if (-not (Test-Path $PlayKeystore)) { throw "Не найден ключ: $PlayKeystore" }
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH     = $PlayKeystore
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_USER     = $PlayKeystoreUser
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = $PlayKeystorePass
} else {
    # debug-ключ: создаём, если его нет
    if (-not (Test-Path $DebugKeystore)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $DebugKeystore) | Out-Null
        & "$Jdk\bin\keytool.exe" -genkeypair -keystore $DebugKeystore -storepass android -keypass android `
            -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 `
            -dname "CN=Android Debug,O=Android,C=US" -deststoretype pkcs12 | Out-Null
    }
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH     = $DebugKeystore
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_USER     = "androiddebugkey"
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = "android"
    $env:GODOT_ANDROID_KEYSTORE_DEBUG_PATH       = $DebugKeystore
    $env:GODOT_ANDROID_KEYSTORE_DEBUG_USER       = "androiddebugkey"
    $env:GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD   = "android"
}

# ---------- пути к SDK/JDK в настройках редактора ----------
# Godot читает их из editor_settings-4.8.tres, поэтому прописываем перед сборкой.
$Settings = "$GodotData\editor_settings-4.8.tres"
if (Test-Path $Settings) {
    $txt = Get-Content $Settings -Raw
    $txt = [regex]::Replace($txt, 'export/android/java_sdk_path\s*=\s*"[^"]*"',    'export/android/java_sdk_path = "' + ($Jdk -replace '\\','/') + '"')
    $txt = [regex]::Replace($txt, 'export/android/android_sdk_path\s*=\s*"[^"]*"', 'export/android/android_sdk_path = "' + ($Sdk -replace '\\','/') + '"')
    Set-Content -Path $Settings -Value $txt -NoNewline
}

# ---------- экспорт ----------
$Preset  = "Android"
$OutFile = if ($Debug) { "android/zerki-town-debug.apk" } else { "android/zerki-town-release.apk" }
$Mode    = if ($Debug) { "--export-debug" } else { "--export-release" }

New-Item -ItemType Directory -Force -Path (Join-Path $ProjectDir "android") | Out-Null

$apk = Join-Path $ProjectDir $OutFile
$log = Join-Path $env:TEMP "godot_android_export.log"
if (Test-Path $apk) { Remove-Item $apk -Force }   # чтобы точно проверить, что файл свежий

$outLog = "$log.out"
$errLog = "$log.err"
Write-Host "Экспорт '$Preset' -> $OutFile ... (это занимает 1-3 минуты)" -ForegroundColor Cyan
# Запускаем через Start-Process: Godot пишет прогресс в stderr, обычный вызов ломает PowerShell 5.1.
# Важно: рабочая папка = папка проекта, путь передаём как ".", иначе кириллица в пути ломается.
$proc = Start-Process -FilePath $Godot -WorkingDirectory $ProjectDir -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $outLog -RedirectStandardError $errLog `
    -ArgumentList @("--headless", "--path", ".", $Mode, $Preset, $OutFile)
Get-Content $outLog, $errLog -ErrorAction SilentlyContinue | Set-Content $log
Write-Host "Godot завершился, код: $($proc.ExitCode)"

# Godot не всегда отдаёт корректный код возврата, поэтому проверяем результат по факту.
$failed = Get-Content $log -ErrorAction SilentlyContinue |
    Where-Object { $_ -match "Project export for preset .* failed|Could not find .*keystore|Не удалось найти хранилище" }
if ($failed) { throw ("Экспорт не удался:`n" + ($failed -join "`n")) }
if (-not (Test-Path $apk)) { throw "APK не создан: $apk" }
Write-Host ("Готово: {0} ({1:N1} МБ, {2:HH:mm:ss})" -f $apk, ((Get-Item $apk).Length / 1MB), (Get-Item $apk).LastWriteTime) -ForegroundColor Green

# ---------- проверка подписи ----------
$apksigner = Get-ChildItem "$Sdk\build-tools" -Directory | Sort-Object Name -Descending |
    ForEach-Object { Join-Path $_.FullName "apksigner.bat" } | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($apksigner) {
    & $apksigner verify $apk 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Host "Подпись APK: OK" -ForegroundColor Green }
    else { Write-Host "ВНИМАНИЕ: APK не подписан!" -ForegroundColor Yellow }
}

# ---------- установка на телефон ----------
if ($Install) {
    $adb = Join-Path $Sdk "platform-tools\adb.exe"
    Write-Host "Устанавливаю на подключённый телефон..." -ForegroundColor Cyan
    & $adb install -r $apk
}
