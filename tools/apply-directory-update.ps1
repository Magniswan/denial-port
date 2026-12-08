param([string]$DeviceSerial = '', [switch]$StartDesktop)
$ErrorActionPreference = 'Stop'
$patchRoot = Join-Path $PSScriptRoot '..\dist\directory-update-20261205'
$patchRoot = (Resolve-Path -LiteralPath $patchRoot).Path
if (!(Test-Path -LiteralPath (Join-Path $patchRoot 'SHA256SUMS'))) { throw 'Prepare the directory update first.' }
if (!$DeviceSerial) {
    $devices = @(& adb devices | Where-Object { $_ -match '^([^\s]+)\s+device$' } | ForEach-Object { ($_ -split '\s+')[0] })
    if ($devices.Count -ne 1) { throw 'Connect exactly one dictionary pen, or pass -DeviceSerial.' }
    $DeviceSerial = $devices[0]
}
$deviceArch = (& adb -s $DeviceSerial shell uname -m | Out-String).Trim()
$deviceKernel = (& adb -s $DeviceSerial shell uname -r | Out-String).Trim()
$deviceCompatible = (& adb -s $DeviceSerial shell cat /proc/device-tree/compatible | Out-String)
if ($deviceArch -ne 'aarch64' -or $deviceKernel -ne '5.10.160' -or $deviceCompatible -notmatch 'rockchip,rk3562-orange-v10') {
    throw 'The attached device does not match the tested RK3562 Orange profile.'
}
$remotePatch = '/userdisk/denial/updates/directory-20261205'
& adb -s $DeviceSerial shell mkdir -p $remotePatch
if ($LASTEXITCODE) { throw 'Cannot create device update directory.' }
& adb -s $DeviceSerial push ($patchRoot + '/.') ($remotePatch + '/')
if ($LASTEXITCODE) { throw 'Directory transfer failed.' }
& adb -s $DeviceSerial shell sh ($remotePatch + '/apply-directory-update.sh')
if ($LASTEXITCODE) { throw 'Directory update failed; inspect the device output above.' }
if ($StartDesktop) {
    & adb -s $DeviceSerial shell miniapp_cli start 8001779591038452 desktop
    if ($LASTEXITCODE) { throw 'Desktop start failed.' }
}
