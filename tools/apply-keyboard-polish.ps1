param([string]$DeviceSerial = '')
$ErrorActionPreference = 'Stop'
$patchRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\dist\keyboard-polish-20261205')).Path
if (!$DeviceSerial) {
    $devices = @(& adb devices | Where-Object { $_ -match '^([^\s]+)\s+device$' } | ForEach-Object { ($_ -split '\s+')[0] })
    if ($devices.Count -ne 1) { throw 'Connect exactly one pen, or pass -DeviceSerial.' }
    $DeviceSerial = $devices[0]
}
$compatible = (& adb -s $DeviceSerial shell cat /proc/device-tree/compatible | Out-String)
if ($LASTEXITCODE -or $compatible -notmatch 'rockchip,rk3562-orange-v10') { throw 'Expected the tested RK3562 Orange profile.' }
$remotePatch = '/userdisk/denial/updates/keyboard-polish-20261205'
& adb -s $DeviceSerial shell mkdir -p $remotePatch
if ($LASTEXITCODE) { throw 'Cannot create update directory.' }
& adb -s $DeviceSerial push ($patchRoot + '/.') ($remotePatch + '/')
if ($LASTEXITCODE) { throw 'Cannot transfer keyboard update.' }
& adb -s $DeviceSerial shell sh ($remotePatch + '/apply-keyboard-polish.sh') $remotePatch
if ($LASTEXITCODE) { throw 'Keyboard update failed; preserve diagnostics.' }
