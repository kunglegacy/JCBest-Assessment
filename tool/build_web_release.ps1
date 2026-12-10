param(
  [string]$BuildId = ""
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($BuildId)) {
  $BuildId = (Get-Date -Format 'yyyyMMddHHmmss')
}

$pub = Get-Content 'pubspec.yaml' -Raw
$verMatch = [regex]::Match($pub, '(?m)^version:\s*([^\+\r\n]+)\+?(\d*)')
$ver = if ($verMatch.Success) { $verMatch.Groups[1].Value.Trim() } else { '2.0.0' }
$num = if ($verMatch.Success -and $verMatch.Groups[2].Value) { $verMatch.Groups[2].Value.Trim() } else { '1' }

Write-Host "Building Flutter Web with APP_BUILD_ID=$BuildId ($ver+$num)..."
flutter build web --release --dart-define="APP_BUILD_ID=$BuildId"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$manifest = @{
  app_name     = 'jc_appraisal_app'
  version      = $ver
  build_number = $num
  build_id     = $BuildId
  package_name = 'jc_appraisal_app'
} | ConvertTo-Json -Depth 3

Set-Content -Path 'build\web\version.json' -Value $manifest -Encoding UTF8
Set-Content -Path 'web\version.json' -Value $manifest -Encoding UTF8

# Stamp unique CACHE_NAME into sw.js so browsers & installed PWAs always detect byte changes
foreach ($swPath in @('web\sw.js', 'build\web\sw.js')) {
  if (Test-Path $swPath) {
    $swRaw = Get-Content $swPath -Raw
    $swUpdated = [regex]::Replace($swRaw, "const CACHE_NAME = '[^']+';", "const CACHE_NAME = 'jc-appraisal-pwa-$BuildId';")
    Set-Content -Path $swPath -Value $swUpdated -Encoding UTF8
  }
}
Write-Host "Stamped build\web\version.json, web\version.json & sw.js with build_id=$BuildId"
