param(
    [string]$IpaPath = "$PSScriptRoot\iSHDarkSword-unsigned.ipa",
    [string]$RemotePath = "/Documents/iSHDarkSword-unsigned.ipa"
)

$ErrorActionPreference = "Stop"
$UsbScript = "C:\Users\xin chao\.gemini\config\skills\laylog\scripts\ios_usb.py"

if (-not (Test-Path $IpaPath)) {
    Write-Error "IPA not found: $IpaPath"
}

Write-Host "[1/2] Checking USB iPhone..."
python $UsbScript devices

Write-Host "[2/2] Pushing $IpaPath -> LCSign ($RemotePath)..."
python $UsbScript push com.huami.LoadController $IpaPath $RemotePath
Write-Host "Done! Open LCSign on iPhone -> Documents -> iSHDarkSword-unsigned.ipa"
