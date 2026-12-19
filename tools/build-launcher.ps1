param(
    [string]$ToolchainRoot = 'D:\CodexWork\flutter-rk3562\tools',
    [string]$Sdk = "$env:USERPROFILE\.agents\skills\haasui-falcon-app\templates\jsapi\iot-miniapp-sdk",
    [string]$Distro = 'QtBuild-24.04',
    [ValidatePattern('^[a-z0-9][a-z0-9.-]*$')][string]$LauncherAbi = 'falcon-aarch64-glibc'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = Join-Path $root 'amr'
$dist = Join-Path $root 'dist'
$node = Join-Path $ToolchainRoot 'node-v18.20.8-win-x64/node.exe'
$cliRoot = Join-Path $env:APPDATA 'npm/node_modules/aiot-vue-cli'
$abiPath = Join-Path $root "catalog/launcher-abis/$LauncherAbi.json"
$abi = Get-Content -LiteralPath $abiPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($LauncherAbi -ne 'falcon-aarch64-glibc') { $dist = Join-Path $dist "launchers/$LauncherAbi" }

function LinuxPath([string]$path) {
    $path = [IO.Path]::GetFullPath($path)
    if ($path -notmatch '^([A-Za-z]):\\(.*)$') { throw "Cannot map path $path" }
    return ('/mnt/' + $Matches[1].ToLowerInvariant() + '/' + $Matches[2].Replace('\','/'))
}

$package = Get-Content -LiteralPath "$project/package.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$stage = Join-Path $root ("build/installer-{0}-{1}" -f $package.version,[guid]::NewGuid().ToString('N'))
$cliVersion = (Get-Content -LiteralPath "$cliRoot/package.json" -Raw -Encoding UTF8 | ConvertFrom-Json).version
if ($cliVersion -ne $package.devDependencies.'aiot-vue-cli') { throw 'Unexpected Falcon CLI version' }
[void](New-Item -ItemType Directory -Path $stage,"$stage/assets","$stage/libs",$dist -Force)
Copy-Item -LiteralPath "$project/support/feedback.png","$project/support/donate.png" -Destination "$stage/assets"
Copy-Item -LiteralPath "$project/src" -Destination $stage -Recurse -Force
Copy-Item -LiteralPath "$root/catalog/changelog.json" -Destination "$stage/src/changelog.json" -Force
Copy-Item -LiteralPath "$project/package.json" -Destination $stage -Force
[IO.File]::WriteAllText("$stage/assets/install-profile.conf", "DENIAL_INSTALL_ROOT=$($abi.installRoot)`n", [Text.Encoding]::ASCII)
& python "$root/catalog/profile_catalog.py" $LauncherAbi "$stage/assets/profiles.json" --framework-only
if ($LASTEXITCODE -ne 0) { throw 'Invalid device catalog' }
[IO.File]::WriteAllText("$stage/assets/launcher-abi", $LauncherAbi, [Text.Encoding]::ASCII)
Copy-Item -LiteralPath "$project/framework-launcher.sh" -Destination "$stage/assets/install-denial.sh" -Force
Copy-Item -LiteralPath "$project/install-online.sh" -Destination "$stage/assets" -Force
Copy-Item -LiteralPath "$project/apply-launcher.sh" -Destination "$stage/assets" -Force
[IO.File]::WriteAllText("$stage/assets/launcher-version", $package.version, [Text.Encoding]::ASCII)
Add-Type -AssemblyName System.Drawing
$icon = [Drawing.Image]::FromFile((Join-Path $root '../denial/assets/branding/denial-discord-icon.png'))
try {
    $thumbnail = [Drawing.Bitmap]::new($icon, 96, 96)
    try { $thumbnail.Save("$stage/icon.png", [Drawing.Imaging.ImageFormat]::Png) } finally { $thumbnail.Dispose() }
} finally { $icon.Dispose() }

$compiler = LinuxPath (Join-Path $ToolchainRoot $abi.compiler)
$library = "$stage/libs/libjsapi_denial_port.so"
$compileOptions = @('-std=gnu11','-O2','-Wall','-Wextra','-Werror','-Wno-unused-parameter',
    '-Wno-cast-function-type','-fPIC','-fvisibility=hidden','-shared','-s','-I',
    (LinuxPath "$Sdk/include"),(LinuxPath "$project/jsapi.c"),'-o',(LinuxPath $library))
& wsl.exe -d $Distro -- $compiler @compileOptions
if ($LASTEXITCODE -ne 0) { throw 'Denial native launcher build failed' }

& wsl.exe -d $Distro -- sh (LinuxPath "$PSScriptRoot/build-fetch.sh") (LinuxPath "$stage/assets") $abi.goarch
if ($LASTEXITCODE -ne 0) { throw 'Downloader build failed' }

Push-Location $stage
try {
    & $node "$cliRoot/src/cli.js" -c -q -p
    if ($LASTEXITCODE -ne 0) { throw 'Falcon AMR build failed' }
    $version = $package.version.Replace('.', '_')
    $artifact = "$($package.appid).$version.amr"
    & python "$PSScriptRoot/check-online-amr.py" $artifact "$project/package.json" $abiPath
    if ($LASTEXITCODE -ne 0) { throw 'AMR content check failed' }
    Copy-Item -LiteralPath $artifact -Destination $dist -Force
    Get-FileHash -LiteralPath "$dist/$artifact" -Algorithm SHA256
} finally { Pop-Location }
$stagePath = (Resolve-Path -LiteralPath $stage).Path
$buildPath = (Resolve-Path -LiteralPath (Join-Path $root 'build')).Path
if ((Split-Path -Parent $stagePath) -eq $buildPath -and
    (Split-Path -Leaf $stagePath) -match '^installer-[0-9.]+-[a-f0-9]{32}$') {
    Remove-Item -LiteralPath $stagePath -Recurse -Force
}
