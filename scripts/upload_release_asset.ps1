param([int]$ReleaseId)

# Uploads an APK to its GitHub release. The token is read from the credential store
# INSIDE this script, so it never appears in a process command line.
$ErrorActionPreference = 'Stop'
$result = Join-Path $env:TEMP 'build6_upload.json'
Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue

try {
  $cred = (("protocol=https`nhost=github.com`n`n") | git credential fill) -split "`n"
  $tok = (($cred | Where-Object { $_ -like 'password=*' }) -join '') -replace '^password=', ''
  if (-not $tok) { throw 'no github credential in the store' }

  $apk = 'c:\Users\mbund\OneDrive\Desktop\Top Project\drinks_calculator_fixed\build\app\outputs\flutter-apk\app-release.apk'
  if (-not (Test-Path -LiteralPath $apk)) { throw "APK not found: $apk" }

  $url = "https://uploads.github.com/repos/mdksako-eng/Drink_Quick_Cal/releases/$ReleaseId/assets?name=app-release.apk"
  $body = & curl.exe -s -X POST -H "Authorization: token $tok" -H 'Content-Type: application/vnd.android.package-archive' --data-binary "@$apk" $url
  $body | Set-Content -LiteralPath $result -Encoding utf8
} catch {
  @{ error = $_.Exception.Message } | ConvertTo-Json | Set-Content -LiteralPath $result -Encoding utf8
}
